# Reach

Controls the owner's Windows PC from their iPhone, to take AnyDesk's place: live screen, mouse, keyboard, sound, files both ways, shared
copy and paste, volume, lock, sleep, starting apps, open windows. "Reach" is a working name. AnyDesk stays installed until the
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
- Protocol 2 (since 1.0): the hello's first byte. Every video packet then also has the time it was sent (16 bits of ms, data from byte 16), for the queue's length.
  A PC with 1.0 still serves phones with 0.3, a phone with 1.0 gets no answer from a PC with 0.3: **update the PC first.**
- Three ways in one connection: `Reliable` for input and answers, a second one (`bulk: true`, 512 pieces, finds the line's speed by itself, a few lost packets
  don't slow it) for files and pictures, and loose packets for picture and sound. What the phone asks for (`Ask_` in `Wire.cs`) carries a number, and so does its answer.
- Video: Desktop Duplication, the chip's converter to NV12, the AMD H.264 encoder through Media Foundation, pieces of 1150 bytes. The phone asks
  again for missing ones and for a whole picture after 400 ms. `Pace` sets the bit rate from loss and waiting time. The AMD encoder ignores a new
  mean rate unless the maximum rate and buffer are set too (measured). Nothing is captured while the phone shows its other pages.
- A Wi-Fi that stops (since 1.1): the phone says at once which picture it has whole (`Inside.seen`, said again after 15, 30 and 60 ms) and the PC holds back new pictures
  while the oldest one it hasn't heard of is more than 70 ms late (120 from outside), so a stop never fills a queue. The phone asks for nothing while nothing
  comes. `Pace` cuts only after two full reports, and at home never below 2.5 Mbit/s. `Air.cs` asks Windows to send these packets first and not to look for other networks meanwhile.
- The first page's small picture (since 1.1): `want` with on = 2. It doesn't wake the PC's screen or keep it on. From outside it stands still after 4 s. A phone never asks a 1.0 for it.
- Sound: what the PC plays (WASAPI loopback), plain at home and AAC from outside, each AAC packet with the piece before it. Silence isn't sent. `Jitter` on the phone.
- Files: `pc/src/Files.cs`, `ios/Core/Transfers.swift`. Both directions go on where they stopped. What comes lies in the app's Documents, "From the PC".
- Clipboard: text and PNG. What password managers mark as private stays on the PC. iOS lets only the app in front write, so the phone keeps it until then.
- As a part of Windows (`pc/src/Service.cs`, `Core.cs`): `-service` starts with Windows and keeps `-desk` running on the screen in use, with Windows' rights: connection,
  picture, input, power. `-desk` starts the person's part (`-quiet`): window, files, apps, clipboard, sound, with the person's rights. They talk through the pipe
  `Reach.Desk`, which takes only the same program from Program Files. Then everything kept lies in `C:\ProgramData\Reach`, closed to everybody but administrators,
  except `log\reach.log`. Without the service one program does it all, and its things are in `%USERPROFILE%\.reach`.
- The pointer isn't in the picture: its place and shape are sent and the phone draws it. `ios/Core/Pointer.swift` moves it at once and lets the PC correct it:
  each move has a number, and the PC says with its place which number that was. The last move is repeated until the PC has it.
- Several PCs (since 1.2): one `Machine` each (`ios/App/Machine.swift`) with its own connection, `Player`, apps and files; `Model` has the list, which of them is
  open (`now`, `stage`) and the settings. On the first page all are connected, and each on shows its small picture. With one open the others keep the
  connection they have but aren't looked for. One that doesn't answer is looked for every 6 s (from outside every 5 min): `Link.patient`, because
  looking means a packet to every address of the Wi-Fi. Sound comes only from the open one. The phone can't tell "asleep" from "off", so it says "Asleep or off".
- The looks: the owner chose them from a mock-up (1 January 2027). PCs stand on shelves (`Home.swift`), the one in use is a small laptop (`DeskView.swift`): picture,
  function keys, a strip with its windows, then trackpad, keyboard, apps or files. Graphite metal, dark keys, white means "on" or "here", red only the
  pointer stick and what can't be taken back. All colours, materials and times are in `Look` (`Pieces.swift`); what is pressed is a `Cap`. No cards, no second accent.
- A PC's layer (`Player.layer`) can be in one place only: `Glass` on the shelf gives it up while `Desk` has it. Opening grows the picture from
  `model.spots[id]`, and the shelves and the laptop exist together only during that movement. `-slow` stretches it for the screenshots.
- Trackpad, keyboard and the red stick go through `Pilot` to the one `DeskController`, so there is one pointer. `Keys.swift` follows the fingers itself (UIKit):
  SwiftUI buttons lose letters when two thumbs type quickly. Upright the second tap on the picture zooms, sideways it is a double click.
- The PC program is C# 5 (Windows' own `csc.exe`) and calls COM by method table slots (`Com.cs`). Keys are sealed with DPAPI in `keys.dat`.
  Nothing of it in AppData: what a Claude session writes there only it can see.
- Away from home (`pc/src/Meet.cs`, `ios/Core/Meet.swift`): the PC listens at a secret place on two free message services (ntfy.sh, ntfy.adminforge.de).
  The phone asks STUN servers for its own address, leaves it there sealed, the PC answers with its own, and both send first. Everything after that goes
  directly. Places and seal come from both lasting keys. Each service sees sealed text and both internet addresses, no more. ntfy.sh allows 250
  messages a day for one address, so the phone waits longer after each failed try (60 s at most).
- Pairing works from outside too: while a code is shown the PC also listens at a place made from the code.
- A network that gives a new door to everybody: the phone opens 220 sockets and the PC guesses 2000 doors.
- From outside the bit rate starts at 4 Mbit/s and ends at 8 (mobile data; "sharp" 16, "data saver" 1.5). Below 1.5 for 3 s the picture becomes 1280x720 at 30,
  above 3 for 3 s full size again. "Sharp" always stays at full size. The rate goes up only when it is used.
- iOS doesn't tell Reach that it was left, Tandem does (`ios/App/Rest.swift`): two Darwin notifications, and `hidden` in `.tandem-state` behind another app.
  Then no pictures and no sound are sent, and after 3 minutes the connection goes too unless files are on their way. A paused app may hear it late or never, so the PC ends a silent connection after 8 s, and the phone opens a new one after
  3 s of silence (5 s from outside).

## Limits known so far
- Sign-in screen, lock screen and windows that run as administrator need the service. Without it Windows hands them out to nobody, and the phone says so.
- The laptop has Modern Standby: asleep it can't be reached or woken by Reach, so the phone warns before Sleep.
- No game controller: that needs someone else's driver.
- Away from home needs Reach open and the PC awake and signed in. No relay: when no direct way is found the phone says so. IPv4 only.
- HDR, a turned screen and a second screen aren't handled: the first screen is shown.

## Why not an existing app
RustDesk (AGPL-3.0) has a free iPhone app with files and most of the list, Sunshine with Moonlight (GPL-3.0) is the smoothest
for games but has no files. Both need a prebuilt Windows program with a service. Own code was chosen for one app that does the whole list inside Tandem.

## Build and test
- `pc\build.cmd` makes `pc\Reach.exe`; a running copy is moved aside. `pc\test.cmd` tests (2 s). `pc\out\tests.exe bench real` measures this PC (numbers only).
- `wsl bash ios/test.sh` tests the phone's core (3 s). `wsl bash ios/test.sh build`, then `pc\live.cmd` runs it against the PC program.
  `node pc/live.js stall` is the same over a made-up bad Wi-Fi (12 Mbit/s, half a second of nothing every 2 s, 1 in 100 lost), `node pc/live.js end` ends it from the PC.
  All listen on their own machine only and are joined through a pipe. Never let a test listen on anything but loopback: Windows then asks the
  owner about its firewall (it did on 1 January 2027, and made two rules by itself that block `tests.exe`; leave them).
- From outside: `Reach.exe -trial <folder>` shows a made picture to a made-up phone (key in `<folder>\key.txt`, a pairing code in `code.txt`, Reach itself closed), and `coretest away <key or code> <seconds>`
  on a machine elsewhere connects to it. `coretest ears` tries the message services.
- The app: push, and `.github/workflows/ios.yml` builds the unsigned .ipa and runs the app on simulators, three parts side by side (a new test must be put into a list in `ci/ios.sh`; `-demo` plays `sample.h264`, a made-up desktop
  from the PC's encoder: `tests.exe film <file>`). `gh run download` gives `Reach.ipa` (in `reach-app`), `results.txt` and the screenshots.
- `ci/icon.ps1` draws the icon. Without the service `pc\shortcut.ps1` puts Reach into the Start menu, with `-Startup` also at sign-in (the owner said yes on 1 January 2027; run it in the owner's terminal, not in a Claude session's shell).
- `pc\tests\window-test.ps1` (30 s) closes and opens Reach like a person does. On 1 January 2027 its window sat at -32000,-32000, so it looked as if it
  didn't open. What moved it isn't known; opening brings it back and logs `the window was off the screen`.
- `pc\out` isn't in the repository. `tests.exe look` counts what the real PC hands out, `tests.exe aac ios\App\sample.aacs` makes the tone for the phone's sound check.

## Measured on 1 January 2027, on the owner's laptop
Made picture, 1920x1080: 58 to 60 a second, encoded in 8 ms, ready to send 10 to 11 ms after the change. Real screen: ready after 18 ms. Whole at the
phone's code in WSL: 12 ms. On the real iPhone: at home 39 pictures a second of a real screen, 31 ms old when shown (95% 75), there and back 11 ms;
from outside over a strict mobile network connected after 1.1 to 1.4 s, 44 to 54 ms old, nothing lost. All with 0.3.
1.0 on the iPhone at home: 20 to 38 pictures a second, 34 to 37 ms old, there and back 2 to 3 ms. An hour later in the same Wi-Fi it stood still again and again
(70 to 1266 ms there and back, pictures up to 2.9 s old) while the PC's own way to the router was clean: the iPhone's side of the Wi-Fi. That is what 1.1 is made for.
On the made-up bad Wi-Fi with stops of 500 ms, 1.0 showed pictures up to 1042 ms old, fell to 0.5 Mbit/s and 1280x720. 1.1: 660 to 760 ms at worst in eight runs of nine, 1028 in one, full size. The check looks at the 98%, because of that one.
1.1 isn't measured on the iPhone yet.

## Letting the phone in, and releases
- `Reach.exe -install <report>` (administrator; "Set up" in the window does the same) puts it into `C:\Program Files\Reach`, adds the service, moves the firewall rule to
  that path, brings keys and paired phones along and takes the old shortcuts away. Also the way to update the PC: `pc\build.cmd`, then `pc\Reach.exe -install`.
  `-uninstall` takes all of it away again. Run both in the owner's terminal.
- Without the service: `pc\allow.ps1` (administrator) adds the one firewall rule and marks the Wi-Fi as Private; `-Undo` takes both back. The rule goes by the path
  of `pc\Reach.exe`. Starting Reach.exe from another place makes Windows ask.
- A release: the version in `ios/project.yml`, a push, and after a run that passed `gh release create v<version> Reach.ipa`. The first time it is
  installed from the .ipa's address. From then on tell the owner: close Reach, then tap Update in Tandem, or wait.

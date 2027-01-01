#!/bin/bash
# One run on GitHub's Mac: the core's checks with Apple's own cryptography, the unsigned .ipa, and the app on a simulator.
set -o pipefail; cd "$(dirname "$0")/../ios" || exit 1
mkdir -p build/out; fail=0
say() { echo "$1" | tee -a build/out/results.txt; }
bash test.sh > build/core.txt 2>&1 & core=$!
if ! [ -x "$HOME/.cache/xcodegen/xcodegen/bin/xcodegen" ]; then
  mkdir -p "$HOME/.cache/xcodegen"
  curl -fsSL https://github.com/yonaskolb/XcodeGen/releases/download/2.49.0/xcodegen.zip -o /tmp/xg.zip && unzip -qo /tmp/xg.zip -d "$HOME/.cache/xcodegen"
fi
"$HOME/.cache/xcodegen/xcodegen/bin/xcodegen" -q || exit 1
n=$(git rev-list --count HEAD)
xcodebuild -project Reach.xcodeproj -scheme Reach -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CURRENT_PROJECT_VERSION="$n" build > build/device.txt 2>&1
if [ $? = 0 ]; then
  rm -rf build/Payload; mkdir build/Payload; cp -R build/device/Build/Products/Release-iphoneos/Reach.app build/Payload/
  (cd build && zip -qry out/Reach.ipa Payload); say "iPhone build: $(du -h build/out/Reach.ipa | cut -f1) -- PASS"
else say "iPhone build -- FAIL"; grep -E "error:" build/device.txt | sort -u | head -30 | tee -a build/out/results.txt; fail=1; fi
wait $core || fail=1; cat build/core.txt | tail -12 | tee -a build/out/results.txt
# The message services through Apple's own network code. They belong to others, so a bad day of theirs fails nothing here.
("${TMPDIR:-/tmp}/reach-coretest" ears || true) 2>&1 | sed "s/Phone core checks/Message services/" | tee -a build/out/results.txt
if [ $fail = 0 ]; then
  sim=$(xcrun simctl list devices available | grep -oE "iPhone 1[0-9] Pro \([0-9A-F-]+\)" | tail -1 | grep -oE "[0-9A-F-]{36}")
  [ -n "$sim" ] || sim=$(xcrun simctl list devices available | grep iPhone | head -1 | grep -oE "[0-9A-F-]{36}")
  xcodebuild -project Reach.xcodeproj -scheme Reach -destination "id=$sim" -derivedDataPath build/sim -resultBundlePath build/ui.xcresult CODE_SIGNING_ALLOWED=NO test > build/ui.txt 2>&1
  if [ $? = 0 ]; then say "App on the simulator -- PASS"; else say "App on the simulator -- FAIL"; grep -E "error:|failed" build/ui.txt | sort -u | head -30 | tee -a build/out/results.txt; fail=1; fi
  xcrun xcresulttool export attachments --path build/ui.xcresult --output-path build/out/shots >/dev/null 2>&1
fi
exit $fail

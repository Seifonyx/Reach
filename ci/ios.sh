#!/bin/bash
# One part of a run on GitHub's Mac. app: the core's checks with Apple's own cryptography, and the unsigned .ipa.
# screens1, screens2: the app on a simulator, half of the tests each. A test that is in neither list fails the run.
set -o pipefail; cd "$(dirname "$0")/../ios" || exit 1
part=${1:-app}; mkdir -p build/out; fail=0
one="testFirstPC testHome testMovement testLocked testOne testFilesAndSettings"; two="testLaptop testKeyboard testPanels testSideways"
say() { echo "$1" | tee -a build/out/results.txt; }
for t in $(grep -oE "func test[A-Za-z]+" UITests/ReachTests.swift | cut -c6-); do case " $one $two " in *" $t "*) ;; *) say "$t is in no part -- FAIL"; exit 1;; esac; done
if ! [ -x "$HOME/.cache/xcodegen/xcodegen/bin/xcodegen" ]; then
  mkdir -p "$HOME/.cache/xcodegen"
  curl -fsSL https://github.com/yonaskolb/XcodeGen/releases/download/2.49.0/xcodegen.zip -o /tmp/xg.zip && unzip -qo /tmp/xg.zip -d "$HOME/.cache/xcodegen"
fi
"$HOME/.cache/xcodegen/xcodegen/bin/xcodegen" -q || exit 1
if [ "$part" = app ]; then
  bash test.sh > build/core.txt 2>&1 & core=$!
  n=$(git rev-list --count HEAD)
  xcodebuild -project Reach.xcodeproj -scheme Reach -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/device \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CURRENT_PROJECT_VERSION="$n" build > build/device.txt 2>&1
  if [ $? = 0 ]; then
    rm -rf build/Payload; mkdir build/Payload; cp -R build/device/Build/Products/Release-iphoneos/Reach.app build/Payload/
    (cd build && zip -qry out/Reach.ipa Payload); say "iPhone build: $(du -h build/out/Reach.ipa | cut -f1) -- PASS"
  else say "iPhone build -- FAIL"; grep -E "error:" build/device.txt | sort -u | head -30 | tee -a build/out/results.txt; fail=1; fi
  wait $core || fail=1; tail -12 build/core.txt | tee -a build/out/results.txt
  # The message services through Apple's own network code. They belong to others, so a bad day of theirs fails nothing here.
  ("${TMPDIR:-/tmp}/reach-coretest" ears || true) 2>&1 | sed "s/Phone core checks/Message services/" | tee -a build/out/results.txt
else
  sim=$(xcrun simctl list devices available | grep -oE "iPhone 1[0-9] Pro \([0-9A-F-]+\)" | tail -1 | grep -oE "[0-9A-F-]{36}")
  [ -n "$sim" ] || sim=$(xcrun simctl list devices available | grep iPhone | head -1 | grep -oE "[0-9A-F-]{36}")
  xcrun simctl boot "$sim" >/dev/null 2>&1 &
  list=$one; [ "$part" = screens2 ] && list=$two
  xcodebuild -project Reach.xcodeproj -scheme Reach -destination "id=$sim" -derivedDataPath build/sim -resultBundlePath build/ui.xcresult CODE_SIGNING_ALLOWED=NO $(printf -- "-only-testing:ReachUITests/ReachTests/%s " $list) test > build/ui.txt 2>&1
  if [ $? = 0 ]; then say "App on the simulator ($part) -- PASS"; else say "App on the simulator ($part) -- FAIL"; grep -E "error:|failed" build/ui.txt | sort -u | head -40 | tee -a build/out/results.txt; fail=1; fi
  xcrun xcresulttool export attachments --path build/ui.xcresult --output-path build/out/shots >/dev/null 2>&1
fi
exit $fail

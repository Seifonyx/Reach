#!/bin/bash
# The phone's core, tested without a phone. In WSL:  bash ios/test.sh         all checks
#                                                    bash ios/test.sh live    against the real PC program (see pc/live.cmd)
cd "$(dirname "$0")"
if [ "$(uname)" = Linux ]; then
  export LD_LIBRARY_PATH=~/toolchains/compat PATH=~/toolchains/swift-6.2-RELEASE-ubuntu24.04/usr/bin:$PATH
  lib="/usr/lib/x86_64-linux-gnu/libcrypto.so.3"; out=~/build/reach-coretest; mkdir -p ~/build
else lib=""; out="${TMPDIR:-/tmp}/reach-coretest"; fi
# Only the live run needs the speed; the checks start sooner without it.
fast=-Onone; case "$1" in build|live|ended) fast=-O;; esac
swiftc -swift-version 5 $fast -j 6 -o "$out" Core/*.swift tools/main.swift $lib || exit 1
[ "$1" = build ] || "$out" "$@"

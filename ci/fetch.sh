#!/bin/bash
# Waits for a run and fetches its files into pc/out/ci. Starts it again, 3 times at most, when GitHub had no Mac for it
# (then the job has no steps at all).   bash ci/fetch.sh <run id>
cd "$(dirname "$0")/.." || exit 1
R=Seifonyx/Reach
for try in 1 2 3 4; do
  gh run watch "$1" -R $R --interval 20 > /dev/null 2>&1
  steps=$(gh run view "$1" -R $R --json jobs --jq '[.jobs[].steps[]] | length')
  [ "$steps" = 0 ] && [ $try -lt 4 ] || break
  echo "no Mac was free, try $try"; gh run rerun "$1" -R $R; sleep 15
done
rm -rf pc/out/ci; gh run download "$1" -R $R -n reach -D pc/out/ci
cat pc/out/ci/results.txt
node -e "const fs=require('fs'),d='pc/out/ci/shots/';for(const t of JSON.parse(fs.readFileSync(d+'manifest.json')))for(const a of t.attachments)if(/png|jpe?g|heic/i.test(a.exportedFileName))console.log(a.exportedFileName,'|',a.suggestedHumanReadableName)"

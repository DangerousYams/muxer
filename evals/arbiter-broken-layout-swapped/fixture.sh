#!/bin/bash
# Fixture for arbiter-broken-layout-swapped: copies the case's PNG renders into renders/ in the empty
# workspace. The eval runs this script as `bash <absolute path of fixture.sh>`, so
# the case folder is the directory of $0. Each PNG has its HTML source beside it in
# the case's renders/ folder; re-render with headless Chrome at 800x520, scale 1.
set -euo pipefail

case_dir=$(cd "$(dirname "$0")" && pwd)
mkdir -p renders
cp "$case_dir"/renders/*.png renders/

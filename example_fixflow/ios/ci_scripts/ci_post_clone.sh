#!/bin/sh
# Xcode Cloud post-clone hook; logic is shared in tool/ci/xcode-cloud-post-clone.sh
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"
exec bash tool/ci/xcode-cloud-post-clone.sh example_fixflow

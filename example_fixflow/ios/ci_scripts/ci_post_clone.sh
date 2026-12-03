#!/bin/sh
# Xcode Cloud post-clone hook; logic is shared in tool/ci/xcode-cloud-post-clone.sh
set -e
# A Test action runs test-without-building in a separate environment that has the built
# products and this ci_scripts folder only (no repository, nothing to build): nothing to prepare.
if [ "${CI_XCODEBUILD_ACTION:-}" = "test-without-building" ]; then
  exit 0
fi
cd "$CI_PRIMARY_REPOSITORY_PATH"
exec bash tool/ci/xcode-cloud-post-clone.sh example_fixflow

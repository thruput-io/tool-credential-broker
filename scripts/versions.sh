#!/usr/bin/env bash
set -euo pipefail

version_cmd=${VERSION_COMMAND:?versions.sh: name the VERSION_COMMAND}
deps=$(printf '%s\n' "${BUILD_DEPS:?versions.sh: name the BUILD_DEPS}" | tr ' ' '\n' | sed 's|.*/||' | tr '\n' ' ')
bash -ec "$version_cmd $deps"
semgrep --version

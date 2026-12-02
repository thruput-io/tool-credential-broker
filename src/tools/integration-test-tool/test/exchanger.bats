bats_require_minimum_version 1.5.0

load "$ROOT_DIR/scripts/test/lib/helper"

setup() {
  STORE_DIR=$(mktemp -d)
  PATH="$STORE_DIR:$ROOT_DIR/build/bin:$PATH"
  STORE_ASKED_FILE="$STORE_DIR/the-store-was-asked"
  export PATH
  printf '%s\n' '#!/bin/sh' 'set -eu' "touch \"$STORE_ASKED_FILE\"" 'exit 1' > "$STORE_DIR/secret-get"
  chmod 755 "$STORE_DIR/secret-get"
  # shellcheck source=src/tools/integration-test-tool/privileged/lib/exchangers/integrationtest.sh
  source "$ROOT_DIR/src/tools/integration-test-tool/privileged/lib/exchangers/integrationtest.sh"
}

teardown() { rm -rf "$STORE_DIR"; }

trading() {
  wants=$1 value=$2
  export wants value
  format downgrade-request.schema.json wants value | exchange
}

asking_plugin() {
  printf '%s' "$1" | exchange
}

@test "the narrow token carries the secret it was handed, not what the plugin expected" {
  run -0 --separate-stderr trading integrationtest/ci/run super-sample-token-123
  [ "$output" = '{"access_token":"sample-token-123-ci-run-allowed"}' ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "a different super-token yields a different narrow token" {
  run -0 --separate-stderr trading integrationtest/ci/run super-9b1e
  [ "$output" = '{"access_token":"9b1e-ci-run-allowed"}' ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "it trades what it was handed and never asks the store" {
  run -0 --separate-stderr trading integrationtest/ci/run super-sample-token-123
  [ "$output" = '{"access_token":"sample-token-123-ci-run-allowed"}' ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
  [ ! -f "$STORE_ASKED_FILE" ]
}

@test "a secret that is not a super-token is refused, and hands over nothing" {
  run -1 --separate-stderr trading integrationtest/ci/run not-a-super-token
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "integrationtest: the secret it was handed is not a super-token it can trade"
}

@test "a secret that is only the prefix is refused" {
  run -1 --separate-stderr trading integrationtest/ci/run super-
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "integrationtest: the secret it was handed is not a super-token it can trade"
}

@test "a capability it does not serve is refused" {
  run -1 --separate-stderr trading github/thruput-io/gettoken/pr/create super-sample-token-123
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "integrationtest: nothing is registered for github/thruput-io/gettoken/pr/create"
}

@test "a downgrade request carrying who is asking is refused by the contract" {
  run -1 --separate-stderr asking_plugin \
    '{"who":"tore","wants":"integrationtest/ci/run","value":"super-sample-token-123"}'
  [ "$output" = "" ]
  expected=$(printf '%s\n%s' \
    'parse: the document does not satisfy downgrade-request.schema.json' \
    'validating https://thruput.io/gettoken/downgrade-request.schema.json: unexpected additional properties ["who"]')
  assert_equal "$(without_kcov_trace "$stderr")" "$expected"
}

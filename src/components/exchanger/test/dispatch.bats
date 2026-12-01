bats_require_minimum_version 1.5.0

load "$ROOT_DIR/scripts/test/lib/helper"

setup() {
  STORE_DIR=$BATS_TEST_TMPDIR/store
  EXCHANGER_DIR=$BATS_TEST_TMPDIR/$(sed -n 's/^exchangers=//p' "$ROOT_DIR/src/components/exchanger/exchanger")
  mkdir -p "$STORE_DIR" "$EXCHANGER_DIR"
  PATH="$STORE_DIR:$ROOT_DIR/src/components/exchanger:$ROOT_DIR/build/bin:$PATH"
  ASKED_FILE="$STORE_DIR/asked"
  ARGS_FILE="$STORE_DIR/args"
  RAN_FILE="$STORE_DIR/the-plugin-ran"
  export PATH
  holding super-sample-token-123
}

teardown() { :; }

holding() {
  STORED=$1
  export STORED
  cat > "$STORE_DIR/secret-get" <<STUB
#!/bin/sh
set -eu
printf '%s' "\$*" > "$ARGS_FILE"
cat > "$ASKED_FILE"
version=0
value=\$STORED
export version value
format secret-get-response.schema.json version value
STUB
  chmod 755 "$STORE_DIR/secret-get"
}

holding_nothing() {
  printf '%s\n' '#!/bin/sh' 'set -eu' 'echo "secret-get: nothing is stored under the key" >&2' 'exit 1' > "$STORE_DIR/secret-get"
  chmod 755 "$STORE_DIR/secret-get"
}

plugged_in() {
  printf '%s\n' 'exchange() {' "  $2" '}' > "$EXCHANGER_DIR/$1.sh"
}

exchanging() {
  jq -nc --arg wants "$1" '{who:"tore",wants:$wants}' | env -C "$BATS_TEST_TMPDIR" exchanger
}

@test "the plugin installed for the first segment is told the whole capability" {
  plugged_in integrationtest "eval \"\$(parse downgrade-request.schema.json wants)\"; access_token=\$wants; export access_token; format downgrade-response.schema.json access_token"
  run -0 --separate-stderr exchanging integrationtest/ci/run
  [ "$(printf '%s' "$output" | jq -r '.access_token')" = "integrationtest/ci/run" ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "the plugin is handed the secret the store holds for its service on standard input" {
  holding super-9b1e
  plugged_in integrationtest "eval \"\$(parse downgrade-request.schema.json value)\"; access_token=\$value; export access_token; format downgrade-response.schema.json access_token"
  run -0 --separate-stderr exchanging integrationtest/ci/run
  [ "$(printf '%s' "$output" | jq -r '.access_token')" = "super-9b1e" ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "the plugin is handed the stored secret byte for byte" {
  printf -v secret '%s\n' super-9b1e
  holding "$secret"
  plugged_in integrationtest "eval \"\$(parse downgrade-request.schema.json value)\"; printf '%s' \"\$value\" > \"$RAN_FILE\"; access_token=narrow-token; export access_token; format downgrade-response.schema.json access_token"
  run -0 --separate-stderr exchanging integrationtest/ci/run
  [ "$output" = '{"access_token":"narrow-token","expires_in":120}' ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
  run -0 --separate-stderr cmp "$RAN_FILE" <(printf '%s' "$secret")
  [ "$output" = "" ]
}

@test "what the plugin writes is the token, and it lives two minutes" {
  plugged_in integrationtest 'cat > /dev/null; access_token=narrow-token; export access_token; format downgrade-response.schema.json access_token'
  run -0 --separate-stderr exchanging integrationtest/ci/run
  [ "$(printf '%s' "$output" | jq -c -S .)" = '{"access_token":"narrow-token","expires_in":120}' ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "the store is asked for the key the service is keyed by, and for no version" {
  plugged_in integrationtest 'cat > /dev/null; access_token=narrow-token; export access_token; format downgrade-response.schema.json access_token'
  run -0 --separate-stderr exchanging integrationtest/ci/run
  [ "$(printf '%s' "$output" | jq -r '.access_token')" = "narrow-token" ]
  [ "$(jq -r '.key' < "$ASKED_FILE")" = "host-privileged/integrationtest" ]
  [ "$(cat "$ARGS_FILE")" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" ""
}

@test "a service the store holds nothing for hands over nothing, and its plugin never runs" {
  holding_nothing
  plugged_in integrationtest "touch \"$RAN_FILE\"; echo narrow-token"
  run -1 --separate-stderr exchanging integrationtest/ci/run
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "secret-get: nothing is stored under the key"
  [ ! -f "$RAN_FILE" ]
}

@test "a capability no plugin serves is refused before the store is asked" {
  run -1 --separate-stderr exchanging nosuch/capability
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "exchanger: no plugin serves nosuch/capability"
  [ ! -f "$ASKED_FILE" ]
}

@test "a plugin that fails takes the request down, and says so" {
  plugged_in integrationtest 'exit 1'
  run -1 --separate-stderr exchanging integrationtest/ci/run
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "exchanger: the plugin serving integrationtest/ci/run failed"
}

@test "a plugin that writes nothing hands over nothing" {
  plugged_in integrationtest 'cat > /dev/null'
  run -1 --separate-stderr exchanging integrationtest/ci/run
  [ "$output" = "" ]
  assert_equal "$(without_kcov_trace "$stderr")" "parse: the document is not JSON: unexpected end of JSON input"
}

@test "a plugin that answers a document without an access token is refused by the contract" {
  plugged_in integrationtest 'cat > /dev/null; echo "{}"'
  run -1 --separate-stderr exchanging integrationtest/ci/run
  [ "$output" = "" ]
  expected=$(printf 'parse: the document does not satisfy downgrade-response.schema.json\nvalidating https://thruput.io/gettoken/downgrade-response.schema.json: required: missing properties: ["access_token"]')
  assert_equal "$(without_kcov_trace "$stderr")" "$expected"
}

@test "a capability whose first segment climbs out of the plugin directory never reaches the lookup" {
  run -1 --separate-stderr exchanging ../../bin/sh
  [ "$output" = "" ]
  expected=$(printf "parse: the document does not satisfy exchange-request.schema.json\nvalidating https://thruput.io/gettoken/exchange-request.schema.json: validating /properties/wants: validating /\$defs/Capability: pattern: \"../../bin/sh\" does not match regular expression \"^[a-z0-9-]+(/[a-z0-9._-]+)+\$\"")
  assert_equal "$(without_kcov_trace "$stderr")" "$expected"
  [ ! -f "$ASKED_FILE" ]
}

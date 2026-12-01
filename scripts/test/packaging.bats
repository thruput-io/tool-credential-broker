bats_require_minimum_version 1.5.0

install_lists() {
  find "$ROOT_DIR/src" -type f -name '*.install' | sort
}

installed_into() {
  install_lists | xargs awk -v want="$1" "\$2 == want { n = split(\$1, p, \"/\"); print p[n] }" | sort
}

destinations() {
  install_lists | xargs awk "{ print \$2 }" | sort -u
}

destinations_reachable_without_gettoken_on_path() {
  destinations | grep -vxE 'usr/bin|usr/lib/gettoken(/.*)?|usr/share/gettoken(/.*)?'
}

@test "the agent's entry point and the tool are the only names on a public PATH" {
  [ "$(installed_into usr/bin)" = "$(printf 'gettoken\nintegration-test-tool')" ]
}

@test "everything else the packaging installs is off a public PATH" {
  run -1 destinations_reachable_without_gettoken_on_path
  [ "$output" = "" ]
}

@test "the exchanger is not something an agent can run" {
  [ "$(installed_into usr/bin)" = "$(installed_into usr/bin | grep -v integrationtest)" ]
  grep -q 'usr/lib/gettoken/exchangers' "$ROOT_DIR/src/tools/integration-test-tool/integration-test-tool-exchanger.install"
}

packaged_control() {
  cp -R "$ROOT_DIR/src" "$BATS_TEST_TMPDIR/src"
  PACKAGE_FORMATS=deb "$ROOT_DIR/scripts/packaging.sh" "$BATS_TEST_TMPDIR/src" > /dev/null
  cat "$BATS_TEST_TMPDIR/src/debian/control"
}

depends_of() {
  packaged_control | awk -v want="$1" '
    $1 == "Package:" { pkg = $2 }
    /^[A-Za-z-]+:/ { in_deps = ($1 == "Depends:") }
    pkg == want && in_deps {
      line = $0
      sub(/^Depends:[[:space:]]*/, "", line)
      n = split(line, parts, /[[:space:],]+/)
      for (i = 1; i <= n; i++) if (parts[i] != "" && parts[i] !~ /^\$/) print parts[i]
    }
  ' | sort
}

component_depends() {
  for pkg in gettoken gettoken-token-requester gettoken-entitlements gettoken-token-service gettoken-exchanger gettoken-secret-manager integration-test-tool-exchanger; do
    depends_of "$pkg"
  done
}

non_contract_depends_of_components() {
  component_depends | grep -vxE 'gettoken-(parse|format|contract-[a-z-]+)'
}

@test "no component package depends on another component package" {
  run -1 non_contract_depends_of_components
  [ "$output" = "" ]
}

@test "each formatted request contract depends on the component that parses it" {
  [ "$(depends_of gettoken-contract-agent-capability-request)" = "$(printf 'gettoken-contract-defs\ngettoken-token-requester')" ]
  [ "$(depends_of gettoken-contract-agent-list-request)" = "gettoken-token-requester" ]
  [ "$(depends_of gettoken-contract-entitlements-request)" = "$(printf 'gettoken-contract-defs\ngettoken-entitlements')" ]
  [ "$(depends_of gettoken-contract-token-request)" = "$(printf 'gettoken-contract-defs\ngettoken-token-service')" ]
  [ "$(depends_of gettoken-contract-exchange-request)" = "$(printf 'gettoken-contract-defs\ngettoken-exchanger')" ]
  [ "$(depends_of gettoken-contract-secret-get-request)" = "$(printf 'gettoken-contract-defs\ngettoken-secret-manager')" ]
  [ "$(depends_of gettoken-contract-downgrade-request)" = "$(printf 'gettoken-contract-defs\nintegration-test-tool-exchanger')" ]
}

@test "the tool package depends on gettoken alone, and the contracts draw in the rest" {
  [ "$(depends_of integration-test-tool)" = "gettoken" ]
}

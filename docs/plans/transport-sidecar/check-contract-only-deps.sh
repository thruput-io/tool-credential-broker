#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
chmod 755 "$work"
trap 'rm -rf "$work"' EXIT

cat > "$work/Packages" <<'PKGS'
Package: gettoken-contract-defs
Version: 0.1.0
Architecture: all

Package: gettoken-parse
Version: 0.1.0
Architecture: all

Package: gettoken-format
Version: 0.1.0
Architecture: all

Package: gettoken-contract-agent-capability-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, gettoken-token-requester

Package: gettoken-contract-agent-list-request
Version: 0.1.0
Architecture: all
Depends: gettoken-token-requester

Package: gettoken-contract-token-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, gettoken-token-service

Package: gettoken-contract-token-response
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-entitlements-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, gettoken-entitlements

Package: gettoken-contract-entitlements-response
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-exchange-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, gettoken-exchanger

Package: gettoken-contract-secret-get-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, gettoken-secret-manager

Package: gettoken-contract-secret-get-request-version
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-secret-get-response
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-secret-put-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-secret-put-response
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken-contract-downgrade-request
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs, integration-test-tool-exchanger

Package: gettoken-contract-downgrade-response
Version: 0.1.0
Architecture: all
Depends: gettoken-contract-defs

Package: gettoken
Version: 0.1.0
Architecture: all
Depends: gettoken-format, gettoken-contract-agent-capability-request, gettoken-contract-agent-list-request

Package: gettoken-token-requester
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-token-request, gettoken-contract-token-response, gettoken-contract-entitlements-request, gettoken-contract-entitlements-response

Package: gettoken-entitlements
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-entitlements-response

Package: gettoken-token-service
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-exchange-request, gettoken-contract-token-response

Package: gettoken-exchanger
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-secret-get-request, gettoken-contract-secret-get-response, gettoken-contract-downgrade-request, gettoken-contract-downgrade-response, gettoken-contract-token-response

Package: gettoken-secret-manager
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-secret-get-request-version, gettoken-contract-secret-get-response, gettoken-contract-secret-put-request, gettoken-contract-secret-put-response

Package: integration-test-tool-exchanger
Version: 0.1.0
Architecture: all
Depends: gettoken-parse, gettoken-format, gettoken-contract-downgrade-response

Package: integration-test-tool
Version: 0.1.0
Architecture: all
Depends: gettoken
PKGS

sed -i 's/^Architecture: all$/Architecture: all\nFilename: dummy.deb\nSize: 1/' "$work/Packages"
printf 'Types: deb\nURIs: file:%s\nSuites: ./\nTrusted: yes\n' "$work" > /etc/apt/sources.list.d/probe.sources
rm -f /etc/apt/sources.list.d/debian.sources
apt-get update > /dev/null
apt-get install --simulate integration-test-tool | awk '/^Inst / { print $2 }' | sort

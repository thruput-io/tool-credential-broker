# shellcheck shell=bash
set -euo pipefail

exchange() {
  set -euo pipefail
  fields=$(parse downgrade-request.schema.json wants value)
  wants='' value=''
  eval "$fields"

  case "$wants" in
    integrationtest/ci/run) ;;
    *) echo "integrationtest: nothing is registered for $wants" >&2; return 1 ;;
  esac

  case "$value" in
    super-?*) ;;
    *) echo "integrationtest: the secret it was handed is not a super-token it can trade" >&2; return 1 ;;
  esac

  access_token="${value#super-}-ci-run-allowed"
  export access_token
  format downgrade-response.schema.json access_token
}

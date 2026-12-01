# 002 — Transport sidecar and contract-only dependencies

|                |                                                                 |
|----------------|-----------------------------------------------------------------|
| Plan           | `docs/plans/transport-sidecar/002-transport-sidecar.md`         |
| Branch         | Multi-branch sequence (M1 → M2 → M3 on PR #74)                  |
| Started        | 2026-11-30                                                      |
| Supersedes     | PR #47 (`b81425c`)                                              |
| ADRs consulted | 31, 29, 28, 26, 25, 24, 23, 21, 20, 19, 13                      |
| ADRs added     | —                                                               |
| Status         | draft                                                           |

## Implementing Agent Instructions

Read this section first, and in full, before touching any code.

**Read before starting.**
`/Users/tore/.gemini/constitution/Definitions.yaml`,
`/Users/tore/.gemini/constitution/WORKFLOW.md`,
`/Users/tore/.gemini/constitution/Rules.yaml`,
`/Users/tore/.gemini/constitution/Principles.yaml`,
`/Users/tore/.gemini/constitution/Rationales.yaml`, and this plan end to end.
They outrank this plan; raise any conflict with the human instead of resolving it
yourself. Also read [ADR 19](../../adrs/0019-components-speak-documents.md),
[ADR 21](../../adrs/0021-a-contract-is-a-package.md),
[ADR 25](../../adrs/0025-privileged-and-unprivileged.md), and
[ADR 26](../../adrs/0026-on-macos-privileged-is-the-installing-account.md).

**Scope.** Implement the milestones in [Execution Plan](#execution-plan), in order.
Anything not in this plan is out of scope — stop and ask rather than extending it.

**Definition of done.** Implementation is complete when every milestone's verification
test passes, `make unit lint` reports success, and both `src/integration-test/test.sh`
and `src/integration-test/test-as-agent.sh` (running `gettoken` and
`integration-test-tool` as `nobody` via `AS_AGENT`) succeed on clean Debian and
Darwin environments.

## Background

Two architectural decisions are already on the books in `docs/adrs/` but only half-realized
in the tree:

1. **ADR 19 ([`0019-components-speak-documents.md`](../../adrs/0019-components-speak-documents.md)):**
   A component reads one document from standard input and writes one document to standard
   output, so components can evolve independently when bound to contracts. Today, each
   component script also owns its transport: it pipes directly into the next component by
   executable name (`printf '%s' "$request" | token-service`, `printf '%s' "$asked" | secret-get`,
   `printf '%s' "$exchange" | exchanger`). Because a pipeline runs in the caller's process tree
   under the caller's UID, `src/integration-test/test-as-agent.sh` (PR #74) fails as soon as
   `gettoken` runs as `nobody`: `secret-get` runs as `nobody` and cannot read the privileged
   account's `~/secrets`.
2. **ADR 21 ([`0021-a-contract-is-a-package.md`](../../adrs/0021-a-contract-is-a-package.md)):**
   *"This is the Bridge Pattern, by Separated Interfaces. Each contract is its own package,
   and a component depends on the contracts it speaks, never on other components directly.
   The package manager can handle compatibility between components and their future variants.
   A package capability can be derived from to pairs of contracts it depends on, discovery
   delivered by the package manager."*
   In commit `d3e628a` (PR #57), `scripts/packaging.sh` gained `components_piped_into()`,
   which greps each script for `| <component>` and emits direct component-to-component
   `Depends` / `depends_on` edges, while `control.in` files also name component packages
   directly. That prevents swapping a local component package for an HTTP/REST client
   package without modifying every caller package.

### What History Already Built (Salvage Inventory)

| Historical source | What it built | What we salvage | What changes |
|---|---|---|---|
| Commit `b81425c` (PR #47, `origin/claude/harmonize-command-interface-kamkvf`) | `src/components/contract/cmd/serve/main.go` (296 lines + 501 lines of Go tests + `serve.bats`); split every component into a `serve` door and a pure `<component>.answers` `stdin -> stdout` script; split `token-requester --list` into `entitlements-requester` | 1. The `.answers` separation: component logic reads one document on `stdin` and writes one on `stdout`, oblivious to transport.<br>2. Boundary validation at the door (`--request`, `--response`, `--field`) before any output leaves.<br>*(Note: `entitlements-requester` and `secret-get-version` are already split into 1-contract-pair scripts on `main` via `f4da138`.)* | `b81425c` was a single +1630-line PR (`[[Keep pull requests small]]` limits PRs to 400 lines) where `.answers` scripts still invoked downstream components by name (`token-service "$request"`). Here we split the work into small branches and make the door a true transport sidecar: listening on a file/socket as a daemon on the inbound side, and routing by contract on the outbound side. |
| Commit `749270a` & `dd6e666` ([ADR 21](../../adrs/0021-a-contract-is-a-package.md)) and `e1abd94` (`scripts/packaging.sh`) | Per-contract packages (`gettoken-contract-<name>`), separate `gettoken-parse` and `gettoken-format` packages, and automatic contract-dependency derivation from the schemas named in each component | Pure contract-dependency derivation in `scripts/packaging.sh` without `components_piped_into()` | Instead of re-adding hardcoded component names to `control.in`, capability discovery between components is expressed through contract packages / virtual contract-pair providers so an HTTP-client package can replace any local component package. |
| Commit `64f4305` ([`shellStreaming.md`](../shell-streaming/research/shellStreaming.md)) & Issue #34 | Unix socket / file-stream daemon patterns separating unprivileged callers from privileged handlers | Local transport sidecar listening on a file/socket under the privileged user (`root` on Debian, `brew` owner on macOS per ADR 26) | Integrated into the `contract` sidecar tooling rather than ad-hoc per-script `socat` wrappers. |
| Issue #33 | Mapping between HTTP status semantics (`400`, `403`, `404`, `500`, `503`) and `sysexits.h` process exit codes in the `contract` module | Closed `Status` enumeration in `src/components/contract` | Ensures a local `.answers` process and a future HTTP/REST client sidecar speak the exact same failure codes across the transport boundary. |
| PR #74 (`51baf85`..`1cc3756`, `src/integration-test/test-as-agent.sh`) | Black-box integration test running `gettoken` and `integration-test-tool` as `nobody` via `AS_AGENT` | The end-to-end acceptance gate proving the unprivileged agent crosses the local transport sidecar to the privileged daemon | Moves from failing (2/8 checks red) to green once the privileged side runs behind the local file/socket transport sidecar. |

### Goals

1. **Transport is separated into a sidecar.** Every component's implementation (`.answers`)
   reads one request document from `stdin` and writes one response document to `stdout`, with
   zero knowledge of how the request arrived (local file/socket daemon vs. HTTP) or how
   downstream requests are transported.
2. **Components depend only on contracts (ADR 21).** `scripts/packaging.sh` and `control.in`
   declare no component-to-component package dependencies; dependencies are derived strictly
   from the contracts a component reads and writes, enabling any component package to be
   replaced by an HTTP-client package that speaks the same contract pair.
3. **Privileged components run as daemons accepting requests on a file/socket.** Unprivileged
   callers (`AS_AGENT` / `nobody`) reach the privileged side through the request file/socket
   without holding read access to `~/secrets`, turning PR #74's `test-as-agent.sh` green on
   both Debian and macOS.

#### Cheapest passing interpretation

| Goal | Cheapest way to "pass" while missing the point | How the goal excludes it |
|---|---|---|
| 1 | Keep `| token-service` and `| secret-get` inside `.answers` scripts while only wrapping the outer entry point. | Every hop between components must go through the transport sidecar by contract, never by piping directly into a sibling component executable. |
| 2 | Delete `components_piped_into` from `packaging.sh` and hardcode `Depends: gettoken-token-service, gettoken-secret-manager` back into `control.in`. | ADR 21 explicitly forbids a component depending on other components directly — neither derived nor handwritten in `control.in`. |
| 3 | Make `~/secrets` world-readable or run `secret-get` via `sudo` so `nobody` can read it in-process. | ADR 25 and ADR 26 forbid `nobody` from seeing `~/secrets` or calling `su`/`sudo`; the privileged component must run under the privileged account as a daemon accepting requests on a file/socket. |

### Non-goals

- Rewriting existing component logic into remote cloud services in this PR (this plan separates
  the transport sidecar and package graph so moving any component to REST is a drop-in package swap).
- Introducing external message brokers (RabbitMQ, Redis, etc.).

## Summary

1. **Salvage and evolve `serve` (`src/components/contract`) into the transport sidecar:**
   - Each component is split into its pure business logic (`<component>.answers`, reading `stdin`
     and writing `stdout`) and its transport configuration (which request contract it accepts and
     which response contract it emits).
   - `token-requester --list` is split out into `entitlements-requester` (salvaged from `b81425c`)
     so every component has a single `(request-contract, response-contract)` signature.
   - Instead of calling downstream components by executable name, a component sends its outbound
     document through the transport client by naming the contract transition, which communicates
     over the local request/response file/socket managed by the sidecar daemon.
2. **Enforce ADR 21 in `scripts/packaging.sh`:**
   - Remove `components_piped_into()` from `scripts/packaging.sh` and remove direct component
     names from `control.in`.
   - Derive package dependencies strictly from the contracts spoken (`parse`, `format`, sidecar,
     and `gettoken-contract-<name>`), plus contract-pair capability wiring so `apt` and `brew`
     install the chain through contract relationships alone.
3. **Run the privileged sidecar daemon in lifecycle / integration tests:**
   - Start the local sidecar daemon under the privileged account (accepting requests on a
     file/socket accessible to the unprivileged agent, while `~/secrets` stays `0700` owned by
     the privileged account).
   - Verify that `src/integration-test/test-as-agent.sh` passes on both Debian (`runuser -u nobody`)
     and macOS (`sudo -u nobody`).

## Discussions

### Contract-mediated dependency graph (`A --> B` means `A` depends on `B`, zero component-to-component edges, zero cycles)

```mermaid
flowchart LR
  ITT["integration-test-tool"] --> GT["gettoken"]

  GT -->|"format"| C_ACR["contract-agent-capability-request"]
  GT -->|"format"| C_ALR["contract-agent-list-request"]

  C_ACR -->|"parsed by"| TR["gettoken-token-requester"]
  C_ALR -->|"parsed by"| TR

  TR -->|"format"| C_ERQ["contract-entitlements-request"]
  TR -->|"parse"| C_ERS["contract-entitlements-response"]
  TR -->|"format"| C_TRQ["contract-token-request"]
  TR -->|"parse"| C_TRS["contract-token-response"]

  C_ERQ -->|"parsed by"| EN["gettoken-entitlements"]
  EN -->|"format"| C_ERS

  C_TRQ -->|"parsed by"| TS["gettoken-token-service"]
  TS -->|"format"| C_XRQ["contract-exchange-request"]
  TS -->|"parse"| C_TRS

  C_XRQ -->|"parsed by"| EX["gettoken-exchanger"]
  EX -->|"format"| C_SGRQ["contract-secret-get-request"]
  EX -->|"parse"| C_SGRS["contract-secret-get-response"]
  EX -->|"format"| C_DRQ["contract-downgrade-request"]
  EX -->|"parse"| C_DRS["contract-downgrade-response"]
  EX -->|"format"| C_TRS

  C_SGRQ -->|"parsed by"| SM["gettoken-secret-manager"]
  SM -->|"format"| C_SGRS
  SM -->|"parse"| C_SGRV["contract-secret-get-request-version"]
  SM -->|"parse"| C_SPRQ["contract-secret-put-request"]
  SM -->|"format"| C_SPRS["contract-secret-put-response"]

  C_DRQ -->|"parsed by"| ITTE["integration-test-tool-exchanger"]
  ITTE -->|"format"| C_DRS
```

| # | Decision | Question put to the human | Answer (verbatim) | Decided by | Rationale | Date |
|---|---|---|---|---|---|---|
| D1 | `depend-only-on-contracts` lands first as M1, before `transport-sidecar` (M2) | "Can 2 be done prior to 1?" | "a component depends on both its contracts outbound and inbound, 1" | human | Every component on `main` already invokes `parse` and `format` for its schemas, so M1 (`depend-only-on-contracts`) can land before M2 (`transport-sidecar`). | 2026-12-01 |
| D2 | Keep `src/components/exchanger` and add one joint contract pair (`downgrade-request.schema.json` and `downgrade-response.schema.json`) shared by `exchanger` and every tool's downgrader | "Should we include removing the central `src/components/exchanger`...?" / "Do those contract names and fields (`downgrade-request.schema.json` and `downgrade-response.schema.json`...) match what you want for M1?" | "why change more? appearantly there is contracts missing" / "each downgrader should not have a schema but the joint one" | human | Keeps the existing `exchanger` component boundary intact and gives the hop between `exchanger` and any tool's downgrader one shared request/response contract pair rather than per-tool schemas. | 2026-12-01 |
| D3 | Swap dependency direction between a request contract and its consumer (`Producer [format *-request] ──> contract-*-request ──> Consumer [parse *-request]`), removing all component-to-component dependencies | "what if the producer of message and it's package swap dependency direction?" / "so we can remove all component to component deps?" / "Which of those two directions do you want `scripts/packaging.sh` to generate?" | "2" | human | Proven in Docker (`docs/plans/transport-sidecar/check-contract-only-deps.sh`): having the request producer depend on `contract-*-request` and `contract-*-request` depend on the component that parses it (while both sides depend on `contract-*-response`) lets `apt` and `brew` pull all 25 packages transitively from `integration-test-tool ──> gettoken` with zero component-to-component dependencies and zero cycles. | 2026-12-01 |

## Open questions

1. **Local file/socket mechanism (for M2/M3):** For the local daemon sidecar accepting requests on a file,
   do you want the Go `serve` binary from `b81425c` extended to listen on a Unix domain socket /
   FIFO file directly (using Go's standard library `net.Listen("unix", ...)` — zero new external
   dependencies per `[[No dependency where the platform serves]]`), or `socat` wrapping `serve`?
2. **Outbound call syntax inside `.answers` (for M2):** When `token-requester.answers` sends a
   `token-request.schema.json` document and awaits `token-response.schema.json`, how should the
   outbound sidecar call be spelled in shell?
   - Option A: `request token-request.schema.json token-response.schema.json` (a small client
     command in `src/components/contract` beside `parse`, `format`, and `serve` that resolves the
     endpoint for that contract pair).
   - Option B: `format` / `parse` themselves pipe to the contract's file/socket path.

## Execution Plan

Per `[[Keep pull requests small]]` (< 400 lines per PR) and `[[Do One Thing]]`, the plan is
split into three sequential branches off `main`, starting with `depend-only-on-contracts` (M1),
followed by `transport-sidecar` (M2), and finishing on `integration-test-proof-of-execution` (M3 / PR #74).

*(Note: `entitlements-requester` and `secret-get-version` already landed on `main` in
`f4da138`, so every component on `main` already speaks a single `(request-contract,
response-contract)` pair.)*

### Goal coverage

| Goal | Delivered by | Branch |
|---|---|---|
| 2 (Components depend only on contracts per ADR 21) | M1 | Branch 1: `depend-only-on-contracts` |
| 1 (Transport separated into sidecar; components pure `stdin -> stdout` calling by contract) | M2 | Branch 2: `transport-sidecar` |
| 3 (Daemon on file/socket; `test-as-agent.sh` passes as `nobody`) | M2, M3 | Branch 3: `integration-test-proof-of-execution` (PR #74) |

### Milestone M1 (Branch 1) — Add missing downgrader contracts & enforce contract-only dependencies (ADR 21)

**Delivers:** Goal 2 (every component — including the tool's downgrader — speaks inbound and outbound contracts and depends only on the contracts it speaks, never on other components directly)

**Steps**

1. Add the joint downgrader contract pair in `src/contracts/` (`downgrade-request.schema.json` and
   `downgrade-response.schema.json`, shared across all tool downgraders per [D2](#discussions)), and
   update `exchanger` and `integrationtest` to speak them via `parse` and `format`.
2. Remove `components_piped_into()` and `$commands` from `scripts/packaging.sh` and remove direct
   component `Depends` (`gettoken-exchanger` on `integration-test-tool-exchanger` and
   `integration-test-tool-exchanger` on `integration-test-tool` in `src/tools/integration-test-tool/control.in`).
   In `scripts/packaging.sh`, wire request contracts in the call direction
   (`Producer [format *-request] ──> contract-*-request ──> Consumer [parse *-request]`) and response
   contracts to both sides (`Component ──> contract-*-response`), so `integration-test-tool ──> gettoken`
   pulls all 25 packages transitively with zero component-to-component dependencies and zero cycles
   ([D3](#discussions)).
3. Add a packaging test in `scripts/test/packaging.bats` (closing Issue #37) asserting that no
   component package depends on another component package and that the contract dependency graph is
   cycle-free.

**Verification:** `bats scripts/test/packaging.bats`, `make unit lint`, and `src/integration-test/test.sh`
pass on clean Debian and Darwin environments.

### Milestone M2 (Branch 2) — Transport sidecar (inbound door + outbound call by contract)

**Delivers:** Goal 1 (full transport separation) and local file/socket sidecar mechanics

**Steps**

1. Salvage `src/components/contract/cmd/serve` from `b81425c` and adapt it into the transport
   sidecar for a component's `(request-contract, response-contract)` pair, plus the outbound
   client command that exchanges a request document for a validated response document by contract.
2. Replace direct component-to-component pipes (`| token-service`, `| exchanger`, `| secret-get`,
   `| entitlements`) inside component scripts with the outbound contract transport call.
3. Pin inbound/outbound contract validation and error propagation with Go unit tests and bats
   unit tests.

**Verification:** `make unit lint` passes; no component script invokes another component's
executable name.

### Milestone M3 (Branch 3 / PR #74) — Privileged daemon lifecycle and `test-as-agent.sh`

**Delivers:** Goal 3 (`test-as-agent.sh` passes as `nobody` on Debian and macOS)

**Steps**

1. Rebase `integration-test-proof-of-execution` (PR #74) onto M1 + M2.
2. Wire package lifecycle so the privileged components run behind the local file/socket sidecar
   daemon under the privileged account (`root` on Debian, `brew` owner on macOS per ADR 26).
3. Run `src/integration-test/test.sh` and `src/integration-test/test-as-agent.sh` on clean Debian
   and Darwin environments.

**Verification:** Both `test.sh` and `test-as-agent.sh` succeed with `AS_AGENT` running `gettoken`
and `integration-test-tool` as `nobody`, and all CI checks on PR #74 go green.

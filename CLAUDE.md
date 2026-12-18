# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Purpose

This is a fork of the **MuleSoft Mule Runtime** (Mule 4 Kernel, `4.10.0-SNAPSHOT`), maintained here to support running **legacy Collibra Connect integrations**. Collibra Connect was the OEM distribution of Mule ESB bundled by Collibra for their integration layer.

The goal is to build a clean local installation of Mule CE (Community Edition) that can host and execute these legacy flows.

---

## Build

### Preferred: use `build.sh`

```bash
./build.sh                   # fast build: skips tests, style checks, GPG signing
./build.sh -pl core          # build a single module
./build.sh -DskipTests=false # run unit tests
```

`build.sh` pins `JAVA_HOME`, verifies Java 17+ and Maven 3.9+, pre-fetches and patches the BOM POMs (see [Known Workarounds](#known-workarounds)), and runs:

```
mvn install -Prelease -DskipGpg=true -DskipTests -DskipVerifications
```

### Raw Maven

```bash
# Fast (skip tests + checks)
mvn -DskipTests -DskipVerifications install

# With unit tests
mvn install

# Full release-style (no GPG)
mvn install -Prelease -DskipGpg=true
```

| Property               | Default | Effect                                      |
|------------------------|---------|---------------------------------------------|
| `skipTests`            | false   | Skip all tests                              |
| `skipVerifications`    | false   | Skip license check, style checks, enforcer  |
| `skipIntegrationTests` | false   | Skip integration tests                      |
| `skipFunctionalTests`  | true    | Skip functional tests (default off)         |
| `skipGpg`              | true    | Skip GPG artifact signing                   |

> **After `mvn -U`:** Force-update re-downloads the BOM POMs and overwrites the patches. Re-run `./build.sh` to re-apply them.

---

## Prerequisites

| Tool     | Minimum | Notes |
|----------|---------|-------|
| Java     | 17      | Will **not** compile on Java 8. Must be on `JAVA_HOME`. |
| Maven    | 3.9     | 3.3.9 (macOS Homebrew default) is too old — Aether `NoSuchMethodError`. |

**Install Java 17 via SDKMAN:**
```bash
curl -s "https://get.sdkman.io" | bash
sdk install java 17.0.10-tem && sdk use java 17.0.10-tem
```

**macOS bash 3.2 caveat:** SDKMAN's init script uses `${var^^}` (bash 4+ syntax), so it won't source on macOS default bash. Set `JAVA_HOME` statically in `~/.bash_profile`:

```bash
export JAVA_HOME="$HOME/.sdkman/candidates/java/current"
export PATH="$JAVA_HOME/bin:$PATH"
```

**Upgrade Maven:**
```bash
brew upgrade maven   # or: sdk install maven 3.9.9 && sdk use maven 3.9.9
```

---

## Architecture

### Module layout

| Directory              | Description                                          |
|------------------------|------------------------------------------------------|
| `core/`                | Mule core API and runtime engine                     |
| `modules/`             | Non-transport extensions (40+ modules)               |
| `tests/`               | Unit, integration, and functional test suites        |
| `buildtools/`          | Checkstyle config, license headers                   |
| `errors/`              | Error type taxonomy                                  |
| `manifest/`            | Runtime manifest metadata                            |
| `runtime-extension-model/` | Extension model schema                           |

### `core/` package structure

`core/src/main/java/org/mule/runtime/core/` is split into three scopes:

- `api/` — public-facing Mule API (stable contracts)
- `internal/` — runtime implementation details (subject to change)
- `privileged/` — APIs exposed only to trusted extensions

### Key modules for Collibra Connect flows

- `modules/spring-config` — Spring XML config parsing (`ArtifactAstConfigurationBuilder`); entry point for loading legacy Mule XML flows
- `modules/extensions-support` — connector and extension class loading, lifecycle wiring
- `modules/deployment` — app deployment lifecycle (`DefaultMuleContainer`)
- `modules/launcher` — runtime bootstrap (`LauncherMuleContainerProvider`)
- `modules/oauth-api` — OAuth provider/consumer contracts

### Test module structure (`tests/`)

- `tests/unit` — fast unit tests (run by default with `mvn install`)
- `tests/functional` / `tests/core-functional-tests` — functional tests (skipped by default; `skipFunctionalTests=true`)
- `tests/infrastructure` — shared test infrastructure and fixtures
- `tests/runner` — test runner harness for Mule app deployments

---

## Collibra Connect Context

Collibra Connect was Mule ESB OEM'd into the Collibra Data Intelligence Cloud platform. Integration flows were authored in Anypoint Studio and deployed as `.jar` (Mule application) archives. To run a legacy flow: build the runtime, then place the `.jar` in the `apps/` directory of the assembled Mule standalone distribution.

| Path                       | Notes                                                                              |
|----------------------------|------------------------------------------------------------------------------------|
| **Keep on Mule CE**        | Existing flows with no active development, or where rewrite cost > business value   |
| **Migrate to Marketplace** | New integrations; Collibra-published Spring Boot templates replace old connectors  |

---

## Distribution assembly

This fork does **not** include a `distributions/` assembly module.  The `build.sh`
target installs core + modules artifacts to `~/.m2/repository`; the standalone
runnable zip is produced by a separate repository:
[mulesoft/mule-distributions](https://github.com/mulesoft/mule-distributions).

To get a runnable standalone after building here:
1. Clone `mulesoft/mule-distributions` alongside this fork
2. Run its build against the locally-installed `4.10.0-SNAPSHOT` artifacts
3. Or: use `singine mule bootstrap --skip-build` pointing at a pre-built zip

The `tests/` aggregator module is **excluded from the build** (`-pl !tests`)
because its sub-modules use `mule-plugin` / `mule-service` Maven packaging,
which requires internal SNAPSHOT plugins (`mule-plugin-maven-plugin:1.10.0-SNAPSHOT`)
not available in the public MuleSoft Nexus.

---

## Known Workarounds

`build.sh` applies these automatically. Documented here for fresh-machine reproduction or after wiping `~/.m2`.

| # | Symptom | Root cause | Fix |
|---|---------|------------|-----|
| 1 | `mvn -version` shows Java 1.8 | SDKMAN init fails under bash 3.2 | Set `JAVA_HOME` statically in `~/.bash_profile` (see Prerequisites) |
| 2 | `[FATAL] Non-resolvable parent POM mule-plugin-mgmt-parent-pom:4.10.0-SNAPSHOT` | Only in MuleSoft internal Nexus | `pom.xml` root already patched to use `4.10.0` (release) |
| 3 | `NoSuchMethodError: RepositoryLayout.getChecksumAlgorithmFactories()` | Maven 3.3.9 ships old Aether; needs 3.9+ | Install Maven 3.9.9 via SDKMAN: `sdk install maven 3.9.9` |
| 4 | `[FATAL] Non-resolvable parent POM mule-runtime-bom-parent:4.10.0-SNAPSHOT` | `mule-runtime-bom` / `mule-tests-bom` declare internal SNAPSHOT parent | `build.sh` pre-fetches and patches BOM POMs in `~/.m2` before Maven runs |
| 5 | `ProjectBuildingException` in `tests/test-processor-chains`, `tests/http-resource-service` | `mule-plugin` / `mule-service` packaging requires internal SNAPSHOT packaging plugins; fails at POM-reading time before any `-pl` filtering | `<module>tests</module>` removed from root `pom.xml` |
| 6 | `Plugin mule-module-maven-plugin:1.10.0-SNAPSHOT could not be resolved` | `org.mule.tools.maven:mule-module-maven-plugin:1.10.0-SNAPSHOT` only in internal Nexus | Pinned to `1.12.0` (latest public) in root `pom.xml` properties |
| 7 | `Plugin mule-extensions-maven-plugin:1.10.0-SNAPSHOT could not be resolved` | `org.mule.runtime.plugins:mule-extensions-maven-plugin:1.10.0-SNAPSHOT` only in internal Nexus | Pinned to `1.12.0` in root `pom.xml` properties |
| 8 | `RequireReleaseVersion failed: This project cannot be a snapshot` | `-Prelease` activates the enforcer's no-SNAPSHOT rule; our project is `4.10.0-SNAPSHOT` | `-Prelease` removed from `build.sh`; default profile leaves `skipNoSnapshotsEnforcerPluginRule=true` |
| 9 | `mule-plugin-maven-plugin:1.10.0-SNAPSHOT` / `mule-service-maven-plugin:1.10.0-SNAPSHOT` unresolvable | Both packaging lifecycle plugins (`org.mule.runtime.plugins`) only in internal Nexus; used by `tests/` sub-modules with `mule-plugin`/`mule-service` packaging | `mule.app.plugins.maven.plugin.version` pinned to `1.12.0` in root `pom.xml`; `tests` module restored to reactor |
| 10 | `Non-resolvable import POM: mule-maven-client-bom:2.5.0-SNAPSHOT` in `tests/infrastructure` | `org.mule:mule-maven-client-bom:2.5.0-SNAPSHOT` only in internal Nexus | `muleMavenClientBomVersion` pinned to `2.7.0` (latest public release) in root `pom.xml` |

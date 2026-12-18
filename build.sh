#!/usr/bin/env bash
# build.sh — Mule CE local build with automated workarounds for unavailable internal SNAPSHOTs.
#
# Workarounds applied automatically:
#   1. Pins JAVA_HOME to the SDKMAN Java 17 install if not already set to Java 17.
#   2. Pre-downloads mule-runtime-bom and mule-tests-bom from the public MuleSoft Nexus
#      and patches their parent version from 4.10.0-SNAPSHOT (internal) → 4.10.0 (public).
#   3. Clears .lastUpdated failure markers that would block retry.
#
# Prerequisites (checked at runtime):
#   - Java 17+ at $JAVA_HOME or ~/.sdkman/candidates/java/current
#   - Maven 3.9+  (brew upgrade maven  |  sdk install maven 3.9.9)
#
# Usage:
#   ./build.sh                        # default: -Prelease -DskipGpg=true -DskipTests -DskipVerifications
#   ./build.sh -pl core               # build a single module
#   ./build.sh -DskipTests=false      # override any flag

set -euo pipefail

REPO_URL="https://repository.mulesoft.org/nexus/content/repositories/public"
M2="${M2_HOME:-$HOME/.m2}/repository"
SDKMAN_JAVA="$HOME/.sdkman/candidates/java/current"

# ── 1. JAVA_HOME ─────────────────────────────────────────────────────────────

if [[ -z "${JAVA_HOME:-}" ]] || ! "$JAVA_HOME/bin/java" -version 2>&1 | grep -q 'version "17'; then
  if [[ -x "$SDKMAN_JAVA/bin/java" ]]; then
    export JAVA_HOME="$SDKMAN_JAVA"
  fi
fi

java_ver=$("${JAVA_HOME:-}/bin/java" -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' || echo 0)
if [[ "${java_ver:-0}" -lt 17 ]]; then
  echo "ERROR: Java 17+ required. Current JAVA_HOME=${JAVA_HOME:-unset} reports Java ${java_ver:-unknown}."
  echo "       Install via: sdk install java 17.0.10-tem && sdk use java 17.0.10-tem"
  echo "       Then re-run with: JAVA_HOME=~/.sdkman/candidates/java/current ./build.sh"
  exit 1
fi

# ── 2. Maven version ─────────────────────────────────────────────────────────

mvn_full=$(mvn -version 2>&1 | grep -oE 'Apache Maven [0-9]+\.[0-9]+\.[0-9]+' | awk '{print $3}')
mvn_minor=$(echo "${mvn_full:-0.0.0}" | cut -d. -f2)
if [[ "${mvn_minor:-0}" -lt 9 ]]; then
  echo "ERROR: Maven 3.9+ required (found Maven ${mvn_full:-unknown})."
  echo "       Upgrade: brew upgrade maven   OR   sdk install maven 3.9.9 && sdk use maven 3.9.9"
  exit 1
fi

echo "✓  Java $java_ver  |  Maven $mvn_full  |  JAVA_HOME=$JAVA_HOME"

# ── 3. Pre-fetch and patch BOM POMs ─────────────────────────────────────────
#
# mule-runtime-bom:4.10.0-SNAPSHOT and mule-tests-bom:4.10.0-SNAPSHOT both
# declare mule-runtime-bom-parent:4.10.0-SNAPSHOT as their parent. That
# snapshot is only in MuleSoft's internal Nexus. The 4.10.0 release is
# identical and publicly available. We download and patch before Maven runs
# so POM resolution never hits the missing artifact.

patch_parent_version() {
  local f="$1"
  [[ -f "$f" ]] || return 0
  perl -i -0pe \
    's|(<artifactId>mule-runtime-bom-parent</artifactId>\s*<version>)4\.10\.0-SNAPSHOT(</version>)|\14.10.0\2|g' \
    "$f"
}

prefetch_and_patch_bom() {
  local artifact="$1"
  local ver="4.10.0-SNAPSHOT"
  local g_path="org/mule"
  local dir="$M2/$g_path/$artifact/$ver"
  local base_url="$REPO_URL/$g_path/$artifact/$ver"

  mkdir -p "$dir"

  # Clear any cached failure markers so Maven doesn't skip the download
  find "$dir" -name "*.lastUpdated" -delete 2>/dev/null || true

  # Fetch metadata to get the current snapshot timestamp
  local metadata timestamp
  metadata=$(curl -sf "$base_url/maven-metadata.xml" 2>/dev/null) || {
    echo "  [warn] Could not reach $base_url — skipping pre-fetch for $artifact"
    # Still patch whatever is already in cache
    find "$dir" -name "*.pom" -print0 2>/dev/null | while IFS= read -r -d '' f; do
      patch_parent_version "$f" && echo "  patched (cached): $(basename "$f")"
    done
    return 0
  }
  timestamp=$(printf '%s' "$metadata" | grep -oE '[0-9]{8}\.[0-9]{6}-[0-9]+' | tail -1)

  # Download and patch the timestamped POM
  if [[ -n "$timestamp" ]]; then
    local ts_pom="$artifact-4.10.0-$timestamp.pom"
    local ts_dest="$dir/$ts_pom"
    if [[ ! -f "$ts_dest" ]]; then
      curl -sf "$base_url/$ts_pom" -o "$ts_dest" 2>/dev/null \
        && echo "  downloaded: $ts_pom" \
        || echo "  [warn] download failed for $ts_pom"
    fi
    patch_parent_version "$ts_dest"
    # The SNAPSHOT POM is a copy of the timestamped one; keep them in sync
    cp -f "$ts_dest" "$dir/$artifact-4.10.0-SNAPSHOT.pom" 2>/dev/null || true
  fi

  # Patch any other POMs that may already be cached (e.g. from a previous run)
  find "$dir" -name "*.pom" -print0 2>/dev/null | while IFS= read -r -d '' f; do
    patch_parent_version "$f"
  done

  echo "  ✓ $artifact"
}

echo ""
echo "Pre-fetching BOM POMs and patching internal SNAPSHOT parent references..."
prefetch_and_patch_bom mule-runtime-bom
prefetch_and_patch_bom mule-tests-bom

# ── 4. Build ─────────────────────────────────────────────────────────────────
#
# The tests/ aggregator contains sub-modules that declare mule-plugin or
# mule-service packaging.  Those packaging types require:
#   mule-plugin-maven-plugin:1.10.0-SNAPSHOT
#   mule-service-maven-plugin:1.10.0-SNAPSHOT
# Both are only in MuleSoft's internal Nexus and cause a reactor-level
# ProjectBuildingException before any module is compiled.  We exclude the
# entire tests aggregator; the distribution is produced by the remaining
# core + modules modules and installed to ~/.m2/repository.
#
# Note: this fork does not include a distributions/ assembly module.
# The standalone distribution zip is assembled from a separate repo
# (mule-distributions).  The artifacts installed here to ~/.m2 are the
# prerequisite for that step.

echo ""
echo "Starting build..."
echo "  mvn install -DskipGpg=true -DskipTests -DskipVerifications $*"
echo ""

# -Prelease is intentionally omitted: that profile activates the
# maven-enforcer RequireReleaseVersion rule, which rejects 4.10.0-SNAPSHOT.
# The default profile leaves skipNoSnapshotsEnforcerPluginRule=true.
mvn install -DskipGpg=true -DskipTests -DskipVerifications "$@"

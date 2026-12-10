#!/usr/bin/env bash
################################################################################
#  Licensed to the Apache Software Foundation (ASF) under one
#  or more contributor license agreements.  See the NOTICE file
#  distributed with this work for additional information
#  regarding copyright ownership.  The ASF licenses this file
#  to you under the Apache License, Version 2.0 (the
#  "License"); you may not use this file except in compliance
#  with the License.  You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
#  Unless required by applicable law or agreed to in writing, software
#  distributed under the License is distributed on an "AS IS" BASIS,
#  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#  See the License for the specific language governing permissions and
# limitations under the License.
################################################################################

# Tests resolve_maven_version.sh with a fake mvn on the PATH, which answers the evaluation of
# minimalMavenBuildVersion with FAKE_VALUE after FAKE_TRANSFER_FAILURES failed downloads, or
# fails with FAKE_ERROR.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
resolver="${script_dir}/resolve_maven_version.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "${work}/bin"
cat > "${work}/bin/mvn" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-v" ]]; then
  echo "Apache Maven 3.9.99 (fake)"
  exit 0
fi
echo x >> "${FAKE_ATTEMPTS}"
if [[ -n "${FAKE_ERROR:-}" ]]; then
  echo "[ERROR] ${FAKE_ERROR}"
  exit 1
fi
if [[ "$(wc -l < "${FAKE_ATTEMPTS}")" -le "${FAKE_TRANSFER_FAILURES:-0}" ]]; then
  echo "[ERROR] Could not transfer artifact org.apache:apache:pom:39 from/to central: status code: 429"
  exit 1
fi
for arg in "$@"; do
  if [[ "$arg" == -Doutput=* ]]; then
    printf '%s' "${FAKE_VALUE:-null object or invalid expression}" > "${arg#-Doutput=}"
  fi
done
EOF
chmod +x "${work}/bin/mvn"

failures=0

# check <name> <wrapper version or -> <minimalMavenBuildVersion or -> <exit> [expected...]
# Each expected is an output line such as maven_version=3.8.6, log:<text> for a log line that
# contains <text>, or attempts=<n> for the number of evaluations.
check() {
  local name="$1" wrapper="$2" value="$3" exit_expected="$4"
  shift 4
  local project="${work}/${name}" rc=0 expected
  mkdir -p "$project"
  if [[ "$wrapper" != "-" ]]; then
    mkdir -p "${project}/.mvn/wrapper"
    echo "distributionUrl=https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/${wrapper}/apache-maven-${wrapper}-bin.zip" \
      > "${project}/.mvn/wrapper/maven-wrapper.properties"
  fi
  local fake_value=""
  [[ "$value" != "-" ]] && fake_value="$value"
  : > "${project}/out"
  : > "${project}/attempts"
  (
    cd "$project"
    PATH="${work}/bin:${PATH}" HOME="$project" FAKE_ATTEMPTS="${project}/attempts" \
      FAKE_VALUE="${fake_value:-null object or invalid expression}" \
      EVALUATE_RETRY_DELAY=0 GITHUB_OUTPUT="${project}/out" GITHUB_STEP_SUMMARY="" \
      bash "$resolver"
  ) > "${project}/log" 2>&1 || rc=$?
  local ok=true
  [[ "$rc" == "$exit_expected" ]] || ok=false
  for expected in "$@"; do
    if [[ "$expected" == log:* ]]; then
      grep -q -F -- "${expected#log:}" "${project}/log" || ok=false
    elif [[ "$expected" == attempts=* ]]; then
      [[ "$(wc -l < "${project}/attempts" | tr -d ' ')" == "${expected#attempts=}" ]] || ok=false
    else
      grep -q -x -F -- "$expected" "${project}/out" || ok=false
    fi
  done
  if [[ "$ok" == "true" ]]; then
    echo "PASS ${name}"
  else
    echo "FAIL ${name}: exit ${rc}, expected ${exit_expected} and $*"
    sed 's/^/    /' "${project}/log" "${project}/out"
    failures=$((failures + 1))
  fi
}

check default - - 0 "maven_version=3.8.6" "maven_source=default"
check wrapper 3.8.6 - 0 "maven_version=3.8.6" "maven_source=Maven wrapper"
check wrapper_satisfies 3.9.16 3.9 0 "maven_version=3.9.16" "maven_source=Maven wrapper"
check wrapper_too_old 3.8.6 3.9 1 "log:The Maven wrapper pins 3.8.6, but the build requires Maven 3.9"
check minimum_3.9 - 3.9 0 "maven_version=3.9.16" "maven_source=minimalMavenBuildVersion 3.9"
check minimum_met_by_default - 3.6.3 0 "maven_version=3.8.6" "maven_source=minimalMavenBuildVersion 3.6.3"
check range_open_end - "[3.9,)" 0 "maven_version=3.9.16"
check range_upper_bound - "[3.9,4.0)" 0 "maven_version=3.9.16"
check range_below_3.9 - "[3.8,3.9)" 0 "maven_version=3.8.6"
check range_exclusive_low - "(3.8.6,)" 0 "maven_version=3.9.16"
check range_excludes_both - "[3.9,3.9.10)" 1 "log:Maven [3.9,3.9.10) (minimalMavenBuildVersion), which the shared CI doesn't provide"
check minimum_not_provided - 4.0 1 "log:which the shared CI doesn't provide; add a Maven wrapper."
check unsupported_spec - "3.9,4" 1 "log:Unsupported minimalMavenBuildVersion '3.9,4'"
FAKE_TRANSFER_FAILURES=1 check transfer_retried - 3.9 0 "maven_version=3.9.16" "attempts=2" \
  "log:Downloading from Maven Central failed, retrying"
FAKE_TRANSFER_FAILURES=3 check transfer_gives_up - 3.9 1 "attempts=3" \
  "log:Could not evaluate minimalMavenBuildVersion"
FAKE_ERROR="Non-resolvable parent POM" check build_error_not_retried - - 1 "attempts=1" \
  "log:Non-resolvable parent POM"

if [[ "$failures" -gt 0 ]]; then
  echo "${failures} test(s) failed"
  exit 1
fi

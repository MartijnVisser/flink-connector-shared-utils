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

# Resolves the Maven version for _resolve_maven_version.yml from the connector checked out in the
# current directory, and writes it to GITHUB_OUTPUT:
#   1. the version in .mvn/wrapper/maven-wrapper.properties, if there is one;
#   2. otherwise, if the build sets minimalMavenBuildVersion (Apache parent 39 does, for its
#      requireMavenVersion rule), Maven 3.8.6 if that satisfies it, else the Maven 3.9 release below;
#   3. otherwise Maven 3.8.6.
# A wrapper that doesn't satisfy minimalMavenBuildVersion fails here, before the build starts.

set -euo pipefail

DEFAULT_MAVEN_VERSION="3.8.6"
MAVEN_39_VERSION="3.9.16"
HELP_PLUGIN="org.apache.maven.plugins:maven-help-plugin:3.5.1"
EVALUATE_RETRY_DELAY="${EVALUATE_RETRY_DELAY:-30}"

version_ge() {
  [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" == "$2" ]]
}

# True if version $1 satisfies a requireMavenVersion spec $2: a bare minimum such as
# "3.9", or a single range such as "[3.9,)" or "[3.9,4.0)".
satisfies() {
  local v="$1" spec="$2"
  if [[ "$spec" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    version_ge "$v" "$spec"
    return
  fi
  if [[ ! "$spec" =~ ^([\[\(])([0-9.]*),([0-9.]*)([\]\)])$ ]]; then
    echo "::error::Unsupported minimalMavenBuildVersion '${spec}'; use a version such as 3.9 or a single range such as [3.9,)."
    exit 1
  fi
  local open="${BASH_REMATCH[1]}" low="${BASH_REMATCH[2]}" high="${BASH_REMATCH[3]}" close="${BASH_REMATCH[4]}"
  if [[ -n "$low" ]]; then
    version_ge "$v" "$low" || return 1
    [[ "$open" == "(" && "$v" == "$low" ]] && return 1
  fi
  if [[ -n "$high" ]]; then
    version_ge "$high" "$v" || return 1
    [[ "$close" == ")" && "$v" == "$high" ]] && return 1
  fi
  return 0
}

wrapper_version=""
if [[ -f .mvn/wrapper/maven-wrapper.properties ]]; then
  wrapper_version=$(grep distributionUrl .mvn/wrapper/maven-wrapper.properties | grep -o -E "/[0-9]+\.[0-9]+\.[0-9]+/" | tr -d '/' || true)
fi

# Evaluated with the runner's own Maven, so that this job downloads no Maven from
# Maven Central; maven-help-plugin 3.5.1 needs Maven 3.6.3 or later.
echo "Evaluating with $(mvn -v | head -n 1)"
local_repo="${HOME}/.m2/repository"
count_artifacts() { { find "$local_repo" -type f \( -name '*.pom' -o -name '*.jar' \) 2>/dev/null || true; } | wc -l; }
artifacts_before=$(count_artifacts)
eval_dir=$(mktemp -d)
# Maven Central answers bursts with 429 Too Many Requests, so retry transfer failures.
for attempt in 1 2 3; do
  if mvn -B -q -N "${HELP_PLUGIN}:evaluate" -Dexpression=minimalMavenBuildVersion \
      -Doutput="${eval_dir}/value" > "${eval_dir}/log" 2>&1; then
    break
  fi
  if [[ "$attempt" == 3 ]] || ! grep -q -E "Could not transfer|Too Many Requests" "${eval_dir}/log"; then
    cat "${eval_dir}/log"
    echo "::error::Could not evaluate minimalMavenBuildVersion from the project's pom.xml."
    exit 1
  fi
  echo "Downloading from Maven Central failed, retrying in $((attempt * EVALUATE_RETRY_DELAY))s"
  sleep $((attempt * EVALUATE_RETRY_DELAY))
done
echo "Downloaded $(( $(count_artifacts) - artifacts_before )) artifacts to evaluate the build"
required=$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "${eval_dir}/value")
if [[ "$required" == "null object or invalid expression" ]]; then
  required=""
fi

if [[ -n "$wrapper_version" ]]; then
  if [[ -n "$required" ]] && ! satisfies "$wrapper_version" "$required"; then
    echo "::error::The Maven wrapper pins ${wrapper_version}, but the build requires Maven ${required} (minimalMavenBuildVersion). Update .mvn/wrapper/maven-wrapper.properties."
    exit 1
  fi
  maven_version="$wrapper_version"
  maven_source="Maven wrapper"
elif [[ -n "$required" ]]; then
  if satisfies "$DEFAULT_MAVEN_VERSION" "$required"; then
    maven_version="$DEFAULT_MAVEN_VERSION"
  elif satisfies "$MAVEN_39_VERSION" "$required"; then
    maven_version="$MAVEN_39_VERSION"
  else
    echo "::error::The build requires Maven ${required} (minimalMavenBuildVersion), which the shared CI doesn't provide; add a Maven wrapper."
    exit 1
  fi
  maven_source="minimalMavenBuildVersion ${required}"
else
  maven_version="$DEFAULT_MAVEN_VERSION"
  maven_source="default"
fi

echo "Maven ${maven_version} (${maven_source})"
{
  echo "maven_version=${maven_version}"
  echo "maven_source=${maven_source}"
} >> "${GITHUB_OUTPUT}"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  echo "### Maven ${maven_version} (${maven_source})" >> "${GITHUB_STEP_SUMMARY}"
fi

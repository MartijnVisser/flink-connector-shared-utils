This repository contains utilities for [Apache Flink](https://flink.apache.org/) connectors.

## Testing the shared workflows

`_testing.yml` runs `ci.yml` against test projects that cover the flink-connector-parent versions and
Maven setups connectors use, and the next one:

| Branch | Parent | Maven |
| --- | --- | --- |
| `test_project` | 1.0.0 | 3.8.6, no wrapper |
| `test_project_parent_1.1` | 1.1.0 | 3.8.6, no wrapper |
| `test_project_maven_wrapper` | 2.0.0 | 3.8.6 from the Maven wrapper |
| `ci_utils` | 2.0.0 | 3.8.6, no wrapper |
| `test_project_maven_3.9` | 2.0.0 | 3.9 from `minimalMavenBuildVersion`, as parent 3.0.0 will require |

The changes between these branches are what a connector needs to move to the next parent, for
example [1.1.0 to 2.0.0](https://github.com/apache/flink-connector-shared-utils/compare/test_project_parent_1.1...test_project_maven_wrapper),
where the 2.0.0 branch also adds the Maven wrapper.

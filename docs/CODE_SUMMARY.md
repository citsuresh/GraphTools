# Code Summary

GraphTools is a .NET 8 console-tool suite that uses Roslyn (Microsoft.CodeAnalysis.Workspaces.MSBuild)
to extract a symbol/dependency graph from a .NET solution, persist it as JSON, and query it.

## Project Dependency Graph

```mermaid
graph LR
	Builder[GraphTools.Builder] --> Core[GraphTools.Core]
	Query[GraphTools.Query] --> Core
```

## Symbol Index

### GraphTools.Core
| Symbol | File | Responsibility |
|---|---|---|
| `WorkspaceLoader` | GraphTools.Core/WorkspaceLoader.cs | Opens a solution via `MSBuildWorkspace`, reports load progress. |
| `GraphExtractor` | GraphTools.Core/GraphExtractor.cs | Walks Roslyn compilation symbols (namespaces/types/members) to build `GraphNode`/`GraphEdge` lists (extends, calls, etc.). |
| `ProjectDependencyExtractor` | GraphTools.Core/ProjectDependencyExtractor.cs | Extracts project-to-project reference graph from a `Solution`. |
| `JsonHelper` | GraphTools.Core/JsonHelper.cs | Camel-case JSON (de)serialization helpers for reading/writing graph files. |
| `GraphNormalizer` | GraphTools.Core/GraphNormalizer.cs | Merges stable node IDs across projects, retains all owners, and deduplicates identical edge locations; used by Builder and Query, including legacy graphs. |
| `PathUtils` | GraphTools.Core/PathUtils.cs | Detects paths under `bin`/`obj` build-output folders to exclude generated files. |
| `Models` (GraphNode, GraphEdge, FullGraph, ProjectDependency, ProjectDependencies, DiffReport, ModifiedNode, EdgeKey) | GraphTools.Core/Models.cs | Data contracts for the graph, project deps, and diff report, serialized to JSON. |

### GraphTools.Builder
| Symbol | File | Responsibility |
|---|---|---|
| `Program` (top-level) | GraphTools.Builder/Program.cs | CLI entry point: builds a full or incremental graph (`--solution`, `--output`, `--mode incremental --graph`) and can diff two graphs (`--diff`). |

### GraphTools.Query
| Symbol | File | Responsibility |
|---|---|---|
| `Program` (top-level) | GraphTools.Query/Program.cs | CLI entry point: loads a graph JSON file and answers queries (`--symbol`, `--direction callers|callees`, `--list-symbols --project`). |

### Regression fixture
- `tests/fixtures/LinkedSources`: two projects link the same source file.
- `scripts/Test-SharedSources.ps1`: CLI regression runner for full/incremental/diff/query
  normalization and project ownership; no separate test-project dependencies.

See `docs/KEY_FLOWS.md` for traced end-to-end call flows.

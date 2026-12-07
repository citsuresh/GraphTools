# Project State

> This file is overwritten (not appended) at the end of each working session.

## Current Focus
- 2026-12-07: Fixed duplicate node IDs from shared/linked source compilations.
  Full/incremental builds emit one node per unchanged ID, retaining all owning projects;
  Query/diff accept legacy duplicates. Project listings and the viewer match every owner.
- Verification: solution build succeeded; linked-source CLI runner passed 199 assertions
  (full, legacy/mixed query, diff, unchanged/changed incremental, fresh-full equivalence).
  Viewer JavaScript syntax and ownership behavior checks passed.
- Reported VsCopilotChatVoice graph verified read-only: shared method callers/callees
  returned 1/2 edges, and the shared class appeared once in each of its four owners.
- No staging, commits, pushes or publishing. Temporary regression files removed;
  external source files and graph were not modified.

## Open Tasks / Bugs
- Destination-machine verification remains outstanding. Both tools initialize
  MSBuildLocator and need a compatible installed .NET SDK; Builder also needs the
  analyzed solution's targeting packs/workloads and restored dependencies.
- Existing build warning: Workspace.WorkspaceFailed is obsolete (CS0618).

## Recently Changed Files
- `GraphTools.Core\Models.cs`, `GraphNormalizer.cs`: additive owners and normalization.
- Builder/Query `Program.cs`: normalization, all-owner listings, ownership-aware diff.
- `docs\graph-viewer.html`: shared ownership in counts, filtering and presentation.
- `scripts\Test-SharedSources.ps1`, `tests\fixtures\LinkedSources\*`: regression runner/fixture.
- `README.md`, `docs\CODE_SUMMARY.md`, `DESIGN_DECISIONS.md`, `KEY_FLOWS.md`,
  `PROJECT_STATE.md`: schema, testing, design and session documentation.

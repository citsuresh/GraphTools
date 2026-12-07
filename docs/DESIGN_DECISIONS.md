# Design Decisions

This is an append-only, dated log of non-obvious architectural/design decisions. Never delete
or rewrite prior entries; if a decision is reversed, add a new entry referencing the old one.

## 2024 (inferred, date approximate) - Roslyn workspace via MSBuildWorkspace
- **Decision**: Load solutions using `Microsoft.CodeAnalysis.MSBuild.MSBuildWorkspace` with
  `MSBuildLocator.RegisterDefaults()` called once at process entry in each executable.
- **Rationale**: Enables accurate, compiler-grade symbol resolution across whole solutions
  without reimplementing a C# parser/binder.
- **Alternatives considered**: None recorded.

## (inferred) - Graph persisted as JSON with camelCase
- **Decision**: `FullGraph`/`ProjectDependencies`/`DiffReport` are serialized via
  `JsonHelper` using camelCase property naming and indented output.
- **Rationale**: Keeps output human-readable/diffable and consistent across tools that
  read/write the same schema (`SchemaVersion` field included for forward compatibility).

## (inferred) - Incremental mode merges by file path, not by node id
- **Decision**: Incremental builder detects changed files by last-write-time vs. the existing
  graph's `GeneratedAt`, then removes/replaces nodes and edges whose `FilePath` is in the
  changed set (rather than diffing per-symbol).
- **Rationale**: Simpler and safer than tracking per-symbol identity across edits; avoids
  stale entries for files that no longer exist in the affected project only if they were
  actually re-extracted.
- **Alternatives considered**: Full symbol-level incremental diff (rejected as unnecessary
  complexity for the current use case).

## (inferred) - Build-output files excluded from graph and change detection
- **Decision**: `PathUtils.IsInBuildOutputFolder` filters out any file path with a `bin` or
  `obj` path segment; `GraphExtractor` also skips types whose only declaration location is in
  such generated files (e.g., XAML `.g.cs`).
- **Rationale**: Avoids polluting the graph with generated/duplicate symbols and avoids
  spurious "changed file" detections from build artifacts.

## 2026-08-04 - Upgraded all projects from net8.0 to net10.0
- **Decision**: Changed `TargetFramework` from `net8.0` to `net10.0` in all three project
  files (`GraphTools.Core`, `GraphTools.Builder`, `GraphTools.Query`).
- **Rationale**: The local dev machine's Visual Studio Insiders install only ships the
  x64 `Microsoft.NETCore.App` 10.0.10 shared runtime (no x64 net8.0 runtime), so net8.0-built
  executables failed to launch (`You must install or update .NET to run this application`).
  net10.0 was already available locally, avoiding a separate runtime install.
- **Alternatives considered**: Installing the missing x64 .NET 8 runtime instead of retargeting
  (rejected — net10.0 was already present and simpler to standardize on).

## 2026-08-04 - Reverted to net8.0; added Invoke-GraphTools.ps1 wrapper instead
- **Decision**: Reversed the net10.0 upgrade above. Retargeted all three projects back to
  `net8.0`, and added `tools/Invoke-GraphTools.ps1`, a wrapper script that clears the
  `DOTNET_ROOT` environment variable before invoking `GraphTools.Builder.exe`/
  `GraphTools.Query.exe`, then delegates to the real exe.
- **Rationale**: Root-caused the original launch failure: it was never a real net8.0
  incompatibility — the x64 net8.0 shared runtime IS installed machine-wide
  (`C:\Program Files\dotnet\shared\Microsoft.NETCore.App\8.0.29`). The failure only happened
  because the calling PowerShell session had inherited `DOTNET_ROOT` from Visual Studio
  Insiders, pinned to its own bundled `net10.0` runtime folder, which the apphost respects
  over the machine-wide install. net10.0's SDK/runtime on this machine is also preview/RC
  (`NETSDK1057` warning), which is a weaker foundation than net8.0 LTS for a tool meant to be
  reused across many other projects/machines via this skill. Clearing `DOTNET_ROOT` in a
  wrapper script fixes the actual root cause without depending on a preview runtime or
  requiring every other machine/project using this tool to have net10 installed.
- **Alternatives considered**: Keeping net10.0 (rejected — depends on a preview SDK/runtime
  and would require net10 on every machine this tool is invoked from); permanently changing
  the machine/user-wide `DOTNET_ROOT` environment variable (rejected — Visual Studio Insiders
  sets it deliberately for its own embedded tooling; changing it globally risked breaking that
  unrelated behavior. A per-invocation wrapper is more targeted).

## 2026-12-04: MSBuild registration survives an SDK newer than the runtime (version 2)

- **Problem (seen on a second machine):** Builder and Query threw `No instances of MSBuild could be detected` from `MSBuildLocator.RegisterDefaults()`. That machine had Visual Studio 2026 Insiders and only .NET SDK 11.0.100, while GraphTools targets net8.0 and ran on runtime 8.0.34.
- **Cause (confirmed by running the same build on runtime 11):** in the .NET Core build of Microsoft.Build.Locator 1.11.2 only .NET SDKs are discovered (Visual Studio setup discovery exists only in the .NET Framework build), and an SDK whose major or minor version is above the running runtime is skipped. Only SDK 11 existed, so nothing was left. The first machine works because it also has an older SDK (5.0.416).
- **Fix:** (1) `RollForward=LatestMajor` in the two executables, so the Builder runs on the newest installed runtime and a newer-only SDK is accepted; the target stays net8.0, so net8 remains the minimum. (2) `GraphTools.Core/MSBuildRegistration.cs`, one helper for both programs: `RegisterDefaults()`, else the highest instance Locator lists, else `vswhere -prerelease` and `RegisterMSBuildPath`; the route used is printed on stderr. The vswhere route loads Visual Studio's .NET Framework MSBuild into a .NET process (worked once, with BuildHost warnings), so it is last.
- **Alternatives:** retarget to net10 or net11 (rejected: needs that runtime on every machine, see the 2026-11 net8 decision); set `DOTNET_ROLL_FORWARD` in a wrapper (rejected: easy to lose; the setting belongs in the runtimeconfig).
- **Not verified here:** the roll-forward setting alone on the failing machine, and a machine with only .NET 8.

## 2026-12-04: stderr notes must not fail the smoke check (version 3)

- **Problem:** version 2 printed `MSBuild registered via ...` on stderr. On the second machine `Install-Skills.ps1 -Remote -Force` built it, then the smoke check failed with that very line as the error ("Smoke check threw: MSBuild registered via RegisterDefaults ..."), so the toolkit was reported `BuildFailed`. The registration itself had worked.
- **Cause:** `Build-Toolkit.ps1` and `tools/Invoke-GraphTools.ps1` run with `$ErrorActionPreference = 'Stop'`. On Windows PowerShell 5.1 a native program's stderr line, once redirected (`2>&1`), becomes a terminating error under 'Stop'. Both scripts needed the fix: the smoke check alone still failed because the wrapper's own 'Stop' applied where the program runs.
- **Fix:** the smoke check and the wrapper run the native program under 'Continue' and judge by exit code and output only. The stderr note stays: it says which MSBuild route was used. Reproduced and fixed with the installer's own script (BUILD: Failed, then BUILD: OK, version 3 and the marker written).
- **Lesson:** the first release was only smoke-run through the .exe files, never through the installer's build script. A change to a tool's output streams needs one run of `Build-Toolkit.ps1` before release.

## 2026-12-07 - Shared symbols retain stable IDs and all project owners
- **Decision**: Normalize graph nodes by ordinal ID, retaining the first declaration's
  scalar fields and legacy `project`, and union all owners into a sorted `projects` list.
  Keep schema version 1.0 (an additive field), node IDs, CLI flags and output names unchanged.
  Normalize full/incremental output and Query/diff inputs through one Core helper, so older
  duplicate-ID graphs remain usable. Project listings and the viewer match every owner.
- **Rationale**: Linked C# source files are compiled into multiple projects and previously
  produced duplicate IDs, crashing dictionary lookups. All owners must survive merging;
  diffs compare ownership as a set and report `projects changed` when it changes.
- **Edges**: Deduplicate by type/source/target/file/line to preserve distinct reference
  locations. Diff still reports relationships by type/source/target, once per relationship.
- **Alternatives rejected**: Project-qualified IDs break existing skill query templates;
  keeping only the first node without merging ownership hides shared symbols from projects.
- **Validation**: A two-project linked-source fixture and PowerShell CLI regression runner
  exercise full, legacy/mixed query, diff, and unchanged/changed incremental paths without
  introducing a test framework or additional package dependencies.

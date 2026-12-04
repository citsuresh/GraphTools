using System.Diagnostics;
using Microsoft.Build.Locator;

namespace GraphTools.Core;

/// <summary>
/// Registers an MSBuild for the workspace loader. Call once, first thing in Main.
/// Order: (1) MSBuildLocator.RegisterDefaults(); (2) the highest instance MSBuildLocator can list; (3) vswhere, newest
/// Visual Studio including prerelease. In the .NET Core build of Microsoft.Build.Locator only .NET SDKs are discovered, and
/// an SDK newer than the running runtime is skipped, so RegisterDefaults() throws on a machine whose only SDK is newer
/// than the runtime (seen: SDK 11 only, running on .NET 8). The projects roll forward to the newest runtime to avoid that;
/// routes 2 and 3 are the safety net. Whichever route registers MSBuild is reported on stderr (stdout may carry JSON).
/// </summary>
public static class MSBuildRegistration
{
    public static string Register()
    {
        if (MSBuildLocator.IsRegistered) return "already registered";
        string firstError;
        try
        {
            var instance = MSBuildLocator.RegisterDefaults();
            return Report("RegisterDefaults", instance.Name, instance.MSBuildPath);
        }
        catch (InvalidOperationException ex) { firstError = ex.Message; }

        var best = MSBuildLocator.QueryVisualStudioInstances()
            .OrderByDescending(i => i.Version)
            .FirstOrDefault();
        if (best != null)
        {
            MSBuildLocator.RegisterInstance(best);
            return Report("highest listed instance", best.Name, best.MSBuildPath);
        }

        var vs = FindWithVsWhere(out var tried);
        if (vs != null)
        {
            MSBuildLocator.RegisterMSBuildPath(vs);
            return Report("vswhere (Visual Studio MSBuild)", "Visual Studio", vs);
        }

        throw new InvalidOperationException(
            "No MSBuild could be registered. " + firstError + " Tried: RegisterDefaults, the Locator instance list, " + tried + ". " +
            "Install a .NET SDK that matches a runtime on this machine, or Visual Studio with the MSBuild component.");
    }

    static string Report(string route, string name, string path)
    {
        var line = $"MSBuild registered via {route}: {name} at {path}";
        Console.Error.WriteLine(line);
        return line;
    }

    static string? FindWithVsWhere(out string tried)
    {
        tried = "vswhere (not found)";
        var pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
        var exe = Path.Combine(pf86, "Microsoft Visual Studio", "Installer", "vswhere.exe");
        if (!File.Exists(exe)) return null;
        tried = "vswhere (no Visual Studio with the MSBuild component)";
        try
        {
            var psi = new ProcessStartInfo(exe, "-latest -prerelease -products * -requires Microsoft.Component.MSBuild -property installationPath")
            { RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true };
            using var p = Process.Start(psi);
            if (p == null) return null;
            var output = p.StandardOutput.ReadToEnd();
            if (!p.WaitForExit(15000)) { try { p.Kill(); } catch { } return null; }
            var root = output.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).FirstOrDefault();
            if (string.IsNullOrEmpty(root)) return null;
            var bin = Path.Combine(root, "MSBuild", "Current", "Bin");
            return File.Exists(Path.Combine(bin, "MSBuild.exe")) ? bin : null;
        }
        catch (Exception) { return null; }
    }
}

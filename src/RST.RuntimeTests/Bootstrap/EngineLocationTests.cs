// rst-c's own (not vendored): where the bootstrap loads the engine from (feature #17, spec #20 §7; F17 WU5).

using System.IO; // not in WPF's implicit usings
using RST.Bootstrap;
using Xunit;

namespace RST.RuntimeTests.Bootstrap;

/// <summary>
/// <see cref="EngineLocation"/> for both install layouts, on real folders: RST-Machine.msi's
/// (<c>Program Files\RST\R&lt;NN&gt;\RST.Bootstrap.dll</c> with the engine in <c>app\</c> beside it) and RST.msi's
/// (the bootstrap in the per-user Add-Ins folder, the engine in <c>%AppData%\RST\R&lt;NN&gt;\app\</c>). The
/// probe is for <c>app\RST.Engine.dll</c>, never for a bare <c>app\</c> folder (review B1).
/// </summary>
public sealed class EngineLocationTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "rst-engine-location-" + Guid.NewGuid().ToString("N"));

    public EngineLocationTests() => Directory.CreateDirectory(_root);

    public void Dispose()
    {
        try { Directory.Delete(_root, recursive: true); } catch { /* best effort */ }
    }

    private string AppData => Path.Combine(_root, "Roaming");

    private static void Touch(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, "engine");
    }

    [Theory]
    [InlineData("R25", 8, false)]
    [InlineData("R26", 8, false)]
    [InlineData("R25", 10, true)]
    [InlineData("R26", 10, true)]
    [InlineData("R27", 10, false)]
    public void Runtime_selects_the_engine_in_the_same_install_scope(string year, int clr, bool updated)
    {
        var machine = Path.Combine(_root, "Program Files", "RST", year);
        var user = Path.Combine(AppData, "RST", year);
        var addins = Path.Combine(AppData, "Autodesk", "Revit", "Addins", "20" + year[1..]);
        foreach (var (bootstrap, root) in new[] { (machine, machine), (addins, user) })
        {
            var app = Path.Combine(root, "app");
            Touch(Path.Combine(app, "RST.Engine.dll"));
            var (resolved, _) = EngineLocation.Resolve(bootstrap, AppData, year, File.Exists);
            var expected = updated ? Path.Combine(app, "net10") : app;
            // A missing .NET 10 payload must never silently pick the older engine.
            Assert.Equal(expected, EngineLocation.ForRuntime(resolved, year, clr));
            if (year != "R27") Touch(Path.Combine(app, "net10", "RST.Engine.dll"));
            Assert.Equal(expected, EngineLocation.ForRuntime(resolved, year, clr));
        }
    }

    [Theory]
    [InlineData("R27", 8)]
    [InlineData("R25", 9)]
    [InlineData("R26", 11)]
    [InlineData("R28", 10)]
    public void Unsupported_hosts_do_not_guess_an_engine(string year, int clr) =>
        Assert.Throws<PlatformNotSupportedException>(() => EngineLocation.ForRuntime(_root, year, clr));

    [Fact]
    public void Missing_legacy_engine_does_not_redirect_a_machine_install_to_the_user_copy()
    {
        var machine = Path.Combine(_root, "Program Files", "RST", "R26");
        var app = Path.Combine(machine, "app");
        Touch(Path.Combine(app, "net10", "RST.Engine.dll"));
        Touch(Path.Combine(AppData, "RST", "R26", "app", "RST.Engine.dll"));

        var (resolved, layout) = EngineLocation.Resolve(machine, AppData, "R26", File.Exists);
        Assert.Equal(EngineLocation.BesideBootstrap, layout);
        Assert.Equal(Path.Combine(app, "net10"), EngineLocation.ForRuntime(resolved, "R26", 10));
        Assert.Equal(app, EngineLocation.ForRuntime(resolved, "R26", 8));
    }

    [Fact]
    public void Per_machine_layout_loads_the_engine_beside_the_bootstrap()
    {
        var bootstrapDir = Path.Combine(_root, "Program Files", "RST", "R26");
        Touch(Path.Combine(bootstrapDir, "app", "RST.Engine.dll"));
        // A per-user engine of the same major is present too: the bootstrap's own layout wins.
        Touch(Path.Combine(AppData, "RST", "R26", "app", "RST.Engine.dll"));

        var (appDir, layout) = EngineLocation.Resolve(bootstrapDir, AppData, "R26", File.Exists);

        Assert.Equal(Path.Combine(bootstrapDir, "app"), appDir);
        Assert.Equal(EngineLocation.BesideBootstrap, layout);
    }

    [Fact]
    public void Per_user_layout_loads_the_engine_from_AppData()
    {
        var bootstrapDir = Path.Combine(AppData, "Autodesk", "Revit", "Addins", "2027");
        Directory.CreateDirectory(bootstrapDir);
        Touch(Path.Combine(AppData, "RST", "R27", "app", "RST.Engine.dll"));

        var (appDir, layout) = EngineLocation.Resolve(bootstrapDir, AppData, "R27", File.Exists);

        Assert.Equal(Path.Combine(AppData, "RST", "R27", "app"), appDir);
        Assert.Equal(EngineLocation.PerUser, layout);
    }

    // Review B1: the per-user Add-Ins folder is every vendor's. Another add-in's app\ folder beside RST's
    // bootstrap must not be taken for RST's engine.
    [Fact]
    public void A_foreign_app_folder_beside_a_per_user_bootstrap_still_loads_from_AppData()
    {
        var bootstrapDir = Path.Combine(AppData, "Autodesk", "Revit", "Addins", "2026");
        var foreign = Path.Combine(bootstrapDir, "app");
        Touch(Path.Combine(foreign, "OtherVendor.dll"));
        Touch(Path.Combine(AppData, "RST", "R26", "app", "RST.Engine.dll"));

        var (appDir, layout) = EngineLocation.Resolve(bootstrapDir, AppData, "R26", File.Exists);

        Assert.Equal(Path.Combine(AppData, "RST", "R26", "app"), appDir);
        Assert.Equal(EngineLocation.PerUser, layout);
    }

    [Fact]
    public void A_file_named_app_beside_the_bootstrap_is_not_an_engine_folder()
    {
        var bootstrapDir = Path.Combine(AppData, "Autodesk", "Revit", "Addins", "2025");
        Directory.CreateDirectory(bootstrapDir);
        File.WriteAllText(Path.Combine(bootstrapDir, "app"), "not a folder");

        var (appDir, layout) = EngineLocation.Resolve(bootstrapDir, AppData, "R25", File.Exists);

        Assert.Equal(Path.Combine(AppData, "RST", "R25", "app"), appDir);
        Assert.Equal(EngineLocation.PerUser, layout);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    public void No_bootstrap_folder_falls_back_to_the_per_user_engine(string? bootstrapDir)
    {
        var probed = new List<string>();

        var (appDir, layout) = EngineLocation.Resolve(bootstrapDir, AppData, "R26", p => { probed.Add(p); return true; });

        Assert.Equal(Path.Combine(AppData, "RST", "R26", "app"), appDir);
        Assert.Equal(EngineLocation.PerUser, layout);
        Assert.Empty(probed);
    }

    [Fact]
    public void The_probe_asks_for_the_engine_file_itself()
    {
        var bootstrapDir = Path.Combine(_root, "Program Files", "RST", "R27");
        var probed = new List<string>();

        EngineLocation.Resolve(bootstrapDir, AppData, "R27", p => { probed.Add(p); return false; });

        Assert.Equal(new[] { Path.Combine(bootstrapDir, "app", "RST.Engine.dll") }, probed);
    }

    [Fact]
    public void The_per_user_engine_path_is_returned_even_when_missing_so_the_bootstrap_logs_it()
    {
        var bootstrapDir = Path.Combine(AppData, "Autodesk", "Revit", "Addins", "2026");

        var (appDir, _) = EngineLocation.Resolve(bootstrapDir, AppData, "R26", File.Exists);

        Assert.Equal(Path.Combine(AppData, "RST", "R26", "app"), appDir);
        Assert.False(Directory.Exists(appDir));
    }
}

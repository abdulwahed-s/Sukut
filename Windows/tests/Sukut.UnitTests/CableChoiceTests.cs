using System.Diagnostics;
using System.Text.Json;
using Sukut;
using Xunit;

public sealed class CableChoiceTests
{
    private const string Media = @"ROOT\MEDIA\0000", Hifi = @"ROOT\MEDIA\0007", OwnAdapter = @"ROOT\MEDIA\0042";
    private static Endpoint In(string id, string name, string cable, string own = "") => new() { Id = id, Name = name, Flow = 1, Virtual = 1, Cable = cable, SukutCableAdapter = own };
    private static Endpoint Out(string id, string name, string cable, string own = "") => new() { Id = id, Name = name, Flow = 0, Virtual = 1, Cable = cable, SukutCableAdapter = own };
    private static readonly Endpoint Wide = In("wide", "CABLE In 16ch (VB-Audio Virtual Cable)", ""),
        Input = In("in", "CABLE Input (VB-Audio Virtual Cable)", Media), Output = Out("out", "CABLE Output (VB-Audio Virtual Cable)", Media.ToLowerInvariant()),
        HifiIn = In("hifi", "Hi-Fi Cable Input (VB-Audio Hi-Fi Cable)", Hifi), HifiOut = Out("hifi-out", "Hi-Fi Cable Output (VB-Audio Hi-Fi Cable)", Hifi),
        Own = In("own", "Sukut", OwnAdapter, OwnAdapter), OwnOut = Out("own-out", "Sukut", OwnAdapter, OwnAdapter);
    private static string Pick(Endpoint[] devices, string source = "", string capture = "") =>
        CableChoice.Choose(devices, source, capture) is { } pair ? pair.Source.Id + "+" + pair.Capture.Id : "wait";

    [Fact]
    public void ChoosesOnlyCablesTheEngineAccepts()
    {
        Assert.Equal("in+out", Pick([Input, Wide, Output]));
        Assert.Equal("in+out", Pick([Wide, Input, Output]));
        Assert.Equal("wait", Pick([Wide, Output]));      // CABLE Input arrives later: nothing is saved
        Assert.Equal("wait", Pick([Input]));
        Assert.Equal("in+out", Pick([Wide, Input, Output], "wide", "out")); // saved wrongly by an older version
        Assert.Equal("own+own-out", Pick([Input, Output, Own, OwnOut]));
        Assert.Equal("in+out", Pick([Input, Output, Own, OwnOut], "in", "out"));
        Assert.Equal("in+out", Pick([HifiIn, HifiOut, Input, Output]));
        Assert.Equal("hifi+hifi-out", Pick([HifiIn, Output, Input, HifiOut], "hifi", "out")); // never half of each
        Assert.Equal("CABLE Input", Input.ShortName);
    }

    [Theory]
    [InlineData("unverified virtual pair; choose both endpoints from Sukut Virtual Cable or VB-CABLE", "ready", true, "Cable")]
    [InlineData("unverified virtual pair; choose both", "input-off", true, "InputOff")]
    [InlineData("VB-CABLE output is disconnected", "output-off", true, "OutputOff")]
    [InlineData("anything", "missing", false, "CableMissing")]
    [InlineData("Selected audio output is disconnected", "ready", true, "Output")]
    [InlineData("anything", "ready", false, "Output")]
    [InlineData("disable VB-CABLE Windows Volume Control before using this route", "ready", true, "CableVolume")]
    [InlineData("reopen the source app to restore its audio route", "ready", true, "SourceReopen")]
    [InlineData("0x88890004", "ready", true, "Other")]
    public void EngineWordsBecomeOnePlainProblem(string raw, string cable, bool output, string expected)
    {
        var kind = AudioProblem.Of(raw, cable, output);
        Assert.Equal(expected, kind.ToString());
        foreach (bool arabic in new[] { false, true })
        {
            var (title, text, action) = AudioProblem.Words(kind, arabic);
            Assert.All(new[] { title, text, action }, x => Assert.False(string.IsNullOrWhiteSpace(x) || x.Contains(raw)));
            Assert.Equal(arabic, action.Any(c => c is >= '\u0600' and <= '\u06ff'));
        }
    }

    [Fact]
    public void ClosedSourceAppIsRecognisedEvenWhenItsNumberIsUsedAgain()
    {
        using var app = Process.Start(new ProcessStartInfo("cmd.exe", "/c pause") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true })!;
        string started = SourceAppDiscovery.Started((uint)app.Id);
        Assert.Equal(app.StartTime.ToFileTime().ToString(), started);
        Assert.True(SourceAppDiscovery.Runs((uint)app.Id, started));
        Assert.True(SourceAppDiscovery.Runs((uint)app.Id, ""));   // saved by an older version
        Assert.False(SourceAppDiscovery.Runs((uint)app.Id, "1"));  // the same number, another program
        app.Kill(); app.WaitForExit();
        Assert.False(SourceAppDiscovery.Runs((uint)app.Id, started));
    }

    [Fact]
    public void SourceAndRoutingChoicesSurviveSaving()
    {
        var saved = JsonSerializer.Deserialize(JsonSerializer.Serialize(new UiPreferences { SourcePid = 7, SourceName = "VLC", SourceStarted = "99", ClosedSource = "Edge", ManualRouting = true }.Copy(),
            SukutJsonContext.Default.UiPreferences), SukutJsonContext.Default.UiPreferences)!;
        Assert.Equal(("VLC", "99", "Edge", true), (saved.SourceName, saved.SourceStarted, saved.ClosedSource, saved.ManualRouting));
        var cache = new EndpointSnapshotCache();
        cache.Adopt(new EngineState { EndpointsVersion = 1, CableState = "input-off" });
        Assert.Equal("input-off", cache.Adopt(new EngineState { EndpointsVersion = 1 }).CableState);
    }
}

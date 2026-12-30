namespace Sukut;

/// <summary>
/// Which virtual cable to use. The engine marks the devices it accepts, so a device it would refuse
/// (VB-CABLE's "CABLE In 16ch") is never chosen, offered or saved. The tray makes the same choice (CableChoice.h).
/// </summary>
internal static class CableChoice
{
    internal static bool Pair(Endpoint source, Endpoint capture) =>
        source.Cable.Length > 0 && string.Equals(source.Cable, capture.Cable, StringComparison.OrdinalIgnoreCase);

    /// <summary>Null means "wait": nothing is changed while Windows is still adding its devices.</summary>
    internal static (Endpoint Source, Endpoint Capture)? Choose(IReadOnlyList<Endpoint> endpoints, string savedSource, string savedCapture)
    {
        Endpoint? Match(Endpoint source)
        {
            var sides = endpoints.Where(x => x.Flow == 0 && Pair(source, x)).ToList();
            return sides.Find(x => x.Id == savedCapture) ?? sides.FirstOrDefault();
        }
        int Rank(Endpoint x) => x.Id == savedSource ? 4 : x.SukutCableAdapter.Length > 0 ? 3 : x.Name.StartsWith("CABLE Input", StringComparison.OrdinalIgnoreCase) ? 2 : 1;
        var best = endpoints.Where(x => x.Flow == 1 && x.Cable.Length > 0 && Match(x) != null).OrderByDescending(Rank).FirstOrDefault();
        return best == null ? null : (best, Match(best)!);
    }
}

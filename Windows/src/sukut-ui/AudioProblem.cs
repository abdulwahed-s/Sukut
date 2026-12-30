namespace Sukut;

internal enum AudioProblemKind { None, Cable, InputOff, OutputOff, CableMissing, CableVolume, Output, SourceNeeded, SourceReopen, Other }

/// <summary>Turns the engine's own words into the few problems a person can do something about.</summary>
internal static class AudioProblem
{
    internal static bool IsCableFault(string raw) => Has(raw, "virtual pair", "adapter pairing", "VB-CABLE input", "VB-CABLE output");

    internal static AudioProblemKind Of(string raw, string cableState, bool outputReady)
    {
        if (Has(raw, "Windows Volume Control")) return AudioProblemKind.CableVolume;
        if (Has(raw, "Choose a source app to test Sukut")) return AudioProblemKind.SourceNeeded;
        if (Has(raw, "reopen the source app")) return AudioProblemKind.SourceReopen;
        if (IsCableFault(raw) || cableState is not ("ready" or "")) return OfCable(cableState);
        if (!outputReady || Has(raw, "Selected audio output", "playback device is unavailable", "connected playback device", "Unverified playback adapter")) return AudioProblemKind.Output;
        return AudioProblemKind.Other;
    }

    internal static AudioProblemKind OfCable(string cableState) => cableState switch
    {
        "input-off" => AudioProblemKind.InputOff, "output-off" => AudioProblemKind.OutputOff,
        "missing" => AudioProblemKind.CableMissing, _ => AudioProblemKind.Cable
    };

    internal static (string Title, string Text, string Action) Words(AudioProblemKind kind, bool arabic)
    {
        (string, string, string) W(string title, string text, string action, string titleAr, string textAr, string actionAr) =>
            arabic ? (titleAr, textAr, actionAr) : (title, text, action);
        return kind switch
        {
            AudioProblemKind.Cable => W("Audio cable needs attention", "Sukut could not connect to CABLE Input.", "Fix it",
                "وصلة الصوت تحتاج إلى إصلاح", "تعذّر على سُكوت الاتصال بـ CABLE Input.", "إصلاح"),
            AudioProblemKind.InputOff => W("CABLE Input is off", "Turn it on in Windows sound settings.", "Open sound settings",
                "CABLE Input متوقف", "شغّله من إعدادات صوت ويندوز.", "فتح إعدادات الصوت"),
            AudioProblemKind.OutputOff => W("CABLE Output is off", "Turn it on in Windows sound settings.", "Open sound settings",
                "CABLE Output متوقف", "شغّله من إعدادات صوت ويندوز.", "فتح إعدادات الصوت"),
            AudioProblemKind.CableMissing => W("VB-CABLE is not installed", "Sukut needs it to filter sound.", "Set up",
                "VB-CABLE غير مثبّت", "يحتاج إليه سُكوت لترشيح الصوت.", "إعداد"),
            AudioProblemKind.CableVolume => W("VB-CABLE needs one change", "Turn off Windows Volume Control in its panel.", "Open VB-CABLE",
                "VB-CABLE يحتاج إلى تغيير واحد", "أوقف Windows Volume Control من لوحته.", "فتح VB-CABLE"),
            AudioProblemKind.Output => W("Output disconnected", "Connect it again or choose another one.", "Choose output",
                "انقطع جهاز الإخراج", "أعد توصيله أو اختر جهازًا آخر.", "اختيار الجهاز"),
            AudioProblemKind.SourceNeeded => W("Choose an app", "Sukut Virtual Cable works with one app at a time.", "Choose app",
                "اختر تطبيقًا", "تعمل وصلة سُكوت مع تطبيق واحد في كل مرة.", "اختيار التطبيق"),
            AudioProblemKind.SourceReopen => W("The app was closed", "Open it again so its sound returns to normal.", "Try again",
                "أُغلق التطبيق", "افتحه مجددًا ليعود صوته إلى طبيعته.", "إعادة المحاولة"),
            _ => W("Sound could not start", "Try again. If it happens again, restart Windows.", "Try again",
                "تعذّر تشغيل الصوت", "حاول مجددًا. إن تكرّر ذلك، فأعد تشغيل ويندوز.", "إعادة المحاولة")
        };
    }

    private static bool Has(string raw, params string[] parts) => parts.Any(part => raw.Contains(part, StringComparison.OrdinalIgnoreCase));
}

using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;

namespace Sukut;

/// <summary>
/// A problem with the sound is shown inside the main card, which keeps its size. Small things that are
/// not about the sound, and the closed source app, are short notes at the bottom that go away by themselves.
/// </summary>
public sealed partial class ShellView
{
    private AudioProblemKind _problem;
    private readonly DispatcherTimer _noteTimer = new() { Interval = TimeSpan.FromSeconds(9) };
    private Action? _noteAction;

    private void Error(string message)
    {
        var kind = AudioProblem.Of(message, _state?.CableState ?? "", _state == null || OutputReady);
        if (_rawError == message && _problem == kind) { if (_errorOpen) Status("Attention"); return; }
        ShowProblem(kind, message);
    }
    private void ShowProblem(AudioProblemKind kind, string raw)
    {
        _problem = kind; _rawError = raw; _errorOpen = true;
        if (!_setupVisible && _page != 0) Navigate(0);
        RenderError(); Status("Attention");
    }
    private void CloseProblem()
    {
        // The words are kept, so the same engine message does not open it again.
        _errorOpen = false; RenderError();
        if (_status == "Attention") Status("Off");
    }
    private void ClearProblem() { _rawError = ""; _problem = AudioProblemKind.None; _errorOpen = false; RenderError(); }

    /// <summary>The devices are back, so a message about them is no longer true.</summary>
    private void ReviewProblem()
    {
        if (!_errorOpen || _mode != 0) return;
        bool solved = _problem switch
        {
            AudioProblemKind.InputOff or AudioProblemKind.OutputOff or AudioProblemKind.CableMissing => CableReady,
            AudioProblemKind.Output => OutputReady,
            _ => false
        };
        if (solved) CloseProblem();
    }

    private void RenderError()
    {
        var (title, text, action) = AudioProblem.Words(_problem, Arabic);
        if (SetupErrorBar != null)
        {
            SetupErrorBar.Title = title; SetupErrorBar.Message = text;
            SetupErrorBar.Visibility = _errorOpen ? Visibility.Visible : Visibility.Collapsed; SetupErrorBar.IsOpen = _errorOpen;
        }
        if (ProblemPanel == null) return;
        bool appears = _errorOpen && ProblemPanel.Visibility != Visibility.Visible;
        ProblemPanel.Visibility = _errorOpen ? Visibility.Visible : Visibility.Collapsed;
        PowerContent.Visibility = _errorOpen ? Visibility.Collapsed : Visibility.Visible;
        WaveHost.Visibility = _errorOpen ? Visibility.Collapsed : Visibility.Visible;
        if (!_errorOpen) return;
        ProblemTitle.Text = title; ProblemText.Text = text; ProblemActionText.Text = action;
        ProblemDetails.Content = L("Details", "التفاصيل");
        ProblemDetails.Visibility = _rawError.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(ProblemRound, action);
        ToolTipService.SetToolTip(ProblemRound, action);
        ArabicTypography.Apply(ProblemPanel, Arabic);
        SizeProblem();
        if (appears && FrameworkElementAutomationPeer.FromElement(ProblemTitle) is { } peer) peer.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
    private void SizeProblem()
    {
        if (ProblemPanel == null) return;
        double size = Math.Round(Math.Clamp(PowerCard.Height * .4, 60, 92));
        ProblemRound.Width = ProblemRound.Height = size;
        bool narrow = HomeLayout.ActualWidth < 400;
        ProblemRound.Visibility = narrow ? Visibility.Collapsed : Visibility.Visible;
        ProblemPanel.ColumnSpacing = narrow ? 0 : 22;
    }
    private void ErrorBar_Closed(InfoBar sender, InfoBarClosedEventArgs args) { if (args.Reason == InfoBarCloseReason.CloseButton) CloseProblem(); }

    private async void Problem_Click(object sender, RoutedEventArgs args)
    {
        if (_command || _quitting) return;
        switch (_problem)
        {
            case AudioProblemKind.InputOff or AudioProblemKind.OutputOff:
                await Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:sound-devices")); break;
            case AudioProblemKind.CableMissing: ShowSetup(); _setupStep = 1; UpdateSetupPage(); break;
            case AudioProblemKind.CableVolume: OpenCablePanel_Click(sender, args); CloseProblem(); break;
            case AudioProblemKind.Output: OpenRoute_Click(OutputPicker, args); break;
            case AudioProblemKind.SourceNeeded: OpenRoute_Click(SourcePicker, args); break;
            default:
                if (!_initialized) return;
                CancelAutomaticRestart();
                if (_problem == AudioProblemKind.Cable) await LookForCable();
                await ChangeMode(_mode != 0 ? _mode : _selectedMode, force: true, restart: true);
                break;
        }
    }
    private async void ProblemDetails_Click(object sender, RoutedEventArgs args)
    {
        if (_pickerOpen || _quitting || Root.XamlRoot == null) return;
        var text = new TextBlock { Text = _rawError, IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap, FlowDirection = FlowDirection.LeftToRight, Tag = ArabicTypography.AsIs };
        var dialog = NewPicker(L("Details", "التفاصيل"), new StackPanel { Width = Math.Clamp(Viewport.ActualWidth - 126, 220, 444), Children = { text } });
        dialog.CloseButtonText = L("Close", "إغلاق");
        _pickerOpen = true;
        try { await dialog.ShowAsync(); } finally { _pickerOpen = false; }
    }

    /// <summary>Reads the devices again and takes the pair that works now, whatever was saved.</summary>
    private async Task<bool> LookForCable()
    {
        try { var state = await _engine.RefreshDevices(); _state = state; UpdateEndpoints(state); }
        catch (InvalidOperationException) { return false; }
        var pair = CableChoice.Choose(_endpoints, "", "");
        if (pair == null) return false;
        _preferences.Source = pair.Value.Source.Id; _preferences.Capture = pair.Value.Capture.Id;
        Save();
        return true;
    }

    // ---- The source app ----------------------------------------------------------------------

    private void RememberSource(uint pid, string name)
    {
        _preferences.SourcePid = pid;
        _preferences.SourceName = pid == 0 ? "" : name;
        _preferences.SourceStarted = pid == 0 ? "" : SourceAppDiscovery.Started(pid);
    }
    /// <summary>The chosen app has ended: all system audio is next, and the next start says so.</summary>
    private void ForgetClosedSource()
    {
        if (_preferences.SourcePid == 0) return;
        _preferences.ClosedSource = _preferences.SourceName.Length > 0 ? _preferences.SourceName : "?";
        RememberSource(0, "");
        Save(); RenderSourceAppChoices();
    }
    private bool SourceEnded => _preferences.SourcePid != 0 && !SourceAppDiscovery.Runs(_preferences.SourcePid, _preferences.SourceStarted);
    private void MentionClosedSource()
    {
        string name = _preferences.ClosedSource;
        if (name.Length == 0 || _preferences.SourcePid != 0) return;
        _preferences.ClosedSource = ""; Save();
        if (name == "?") name = L("The app you chose", "التطبيق الذي اخترته");
        Note(L($"{name} was closed. Sukut now filters all system audio.", $"أُغلق {name}. يرشّح سُكوت الآن صوت النظام بالكامل."),
            L("Choose app", "اختيار تطبيق"), () => OpenRoute_Click(SourcePicker, new RoutedEventArgs()));
    }

    // ---- The note ----------------------------------------------------------------------------

    private void Note(string text, string? action = null, Action? run = null)
    {
        _noteTimer.Stop();
        NoteText.Text = text; NoteAction.Content = action; _noteAction = run;
        NoteAction.Visibility = action == null ? Visibility.Collapsed : Visibility.Visible;
        AutomationProperties.SetName(NoteClose, L("Close", "إغلاق"));
        if (_accessibility.HighContrast) NoteBar.ClearValue(Border.BackgroundProperty);
        else { NoteBar.Background = Ink(Dark ? 0x2b2b2eu : 0xffffffu); NoteBar.BorderBrush = Ink(Dark ? 0x48484cu : 0xd7dbdfu); }
        NoteBar.Visibility = Visibility.Visible;
        ArabicTypography.Apply(NoteBar, Arabic);
        if (FrameworkElementAutomationPeer.FromElement(NoteText) is { } peer) peer.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        _noteTimer.Start();
    }
    private void CloseNote() { _noteTimer.Stop(); _noteAction = null; NoteBar.Visibility = Visibility.Collapsed; }
    private void NoteClose_Click(object sender, RoutedEventArgs args) => CloseNote();
    private void NoteAction_Click(object sender, RoutedEventArgs args) { var run = _noteAction; CloseNote(); run?.Invoke(); }
}

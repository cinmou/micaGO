using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MicaGo.App.Controls;
using MicaGo.App.Services;
using MicaGo.App.Views;
using Windows.Graphics;
using Windows.UI;

namespace MicaGo.App;

public sealed class ConnectionWindow : Window
{
    private const double WindowWidth = 640;
    private const double WindowHeight = 560;
    private readonly Grid _windowRoot = new() { Background = null };
    private readonly RowDefinition _titleBarRow = new() { Height = new GridLength(32) };
    private readonly Grid _appTitleBar = new() { Background = null };
    private readonly FrameworkElement _titleBarBrand = TitleBarBrand.Create();
    private readonly ConnectionPage _connectionPage;

    public ConnectionWindow()
    {
        Title = "micaGO";
        AppServices.Current.Localization.ApplyTypography(_windowRoot);
        var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.ico");
        if (File.Exists(iconPath)) AppWindow.SetIcon(iconPath);
        _connectionPage = new ConnectionPage();
        AppServices.Current.Localization.ApplyTypography(_connectionPage);
        Content = BuildContent();
        AppServices.Current.Localization.LanguageChanged += Localization_LanguageChanged;
        Closed += (_, _) =>
        {
            AppServices.Current.Localization.LanguageChanged -= Localization_LanguageChanged;
            Activated -= ConnectionWindow_Activated;
        };
        Activated += ConnectionWindow_Activated;
        if (AppWindowTitleBar.IsCustomizationSupported())
        {
            ExtendsContentIntoTitleBar = true;
            SetTitleBar(_appTitleBar);
            AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
        }
        else _titleBarRow.Height = new GridLength(0);

        SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base };
        _windowRoot.Loaded += WindowRoot_Loaded;
        _windowRoot.ActualThemeChanged += (_, _) => ApplyTitleBarColors();
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
        }
    }

    private UIElement BuildContent()
    {
        _windowRoot.RowDefinitions.Add(_titleBarRow);
        _windowRoot.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _appTitleBar.Children.Add(_titleBarBrand);
        _windowRoot.Children.Add(_appTitleBar);
        Grid.SetRow(_connectionPage, 1);
        _windowRoot.Children.Add(_connectionPage);
        return _windowRoot;
    }

    private void ConnectionWindow_Activated(object sender, WindowActivatedEventArgs args) =>
        TitleBarBrand.SetWindowActive(_titleBarBrand, args.WindowActivationState != Microsoft.UI.Xaml.WindowActivationState.Deactivated);

    private void Localization_LanguageChanged(object? sender, EventArgs e)
    {
        AppServices.Current.Localization.ApplyTypography(_windowRoot);
        AppServices.Current.Localization.ApplyTypography(_connectionPage);
    }

    private async void WindowRoot_Loaded(object sender, RoutedEventArgs e)
    {
        _windowRoot.Loaded -= WindowRoot_Loaded;
        ApplyTitleBarColors();
        ApplyDpiAwareWindowSize();
        await AppServices.Current.Cache.InitializeAsync();
        var theme = await AppServices.Current.Cache.GetSettingAsync("settings.theme");
        _windowRoot.RequestedTheme = theme switch { "light" => ElementTheme.Light, "dark" => ElementTheme.Dark, _ => ElementTheme.Default };
    }

    private void ApplyTitleBarColors()
    {
        if (!AppWindowTitleBar.IsCustomizationSupported()) return;
        var dark = _windowRoot.ActualTheme == ElementTheme.Dark;
        var foreground = dark ? Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xFF, 0, 0, 0);
        AppWindow.TitleBar.ButtonForegroundColor = foreground;
        AppWindow.TitleBar.ButtonInactiveForegroundColor = Color.FromArgb(0x88, foreground.R, foreground.G, foreground.B);
        var transparent = Color.FromArgb(0, 0, 0, 0);
        AppWindow.TitleBar.ButtonBackgroundColor = transparent;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = transparent;
        AppWindow.TitleBar.ButtonHoverBackgroundColor = dark ? Color.FromArgb(0x19, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x19, 0, 0, 0);
        AppWindow.TitleBar.ButtonPressedBackgroundColor = dark ? Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x33, 0, 0, 0);
    }

    private void ApplyDpiAwareWindowSize()
    {
        var scale = _windowRoot.XamlRoot?.RasterizationScale ?? 1;
        var workArea = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var width = Math.Min((int)Math.Round(WindowWidth * scale), workArea.Width);
        var height = Math.Min((int)Math.Round(WindowHeight * scale), workArea.Height);
        AppWindow.MoveAndResize(new RectInt32(
            workArea.X + Math.Max(0, (workArea.Width - width) / 2),
            workArea.Y + Math.Max(0, (workArea.Height - height) / 2), width, height));
    }
}

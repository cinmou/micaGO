using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using MicaGo.App.Services;
using MicaGo.Core.Models;
using System.Runtime.InteropServices;

namespace MicaGo.App;

public partial class App : Application
{
    /// <summary>The chat window. Null while the pairing window is the only window.</summary>
    public static Window MainWindow { get; private set; } = null!;

    private static Microsoft.UI.Dispatching.DispatcherQueue? _dispatcher;
    private static ConnectionWindow? _connectionWindow;
    internal static Window ConnectionHost => _connectionWindow ?? throw new InvalidOperationException("Pairing window is not open.");
    private static bool _switchingWindows;
    private static bool _isExiting;
    private static bool _servicesDisposed;
    private static TrayIconService? _tray;
    // Keep the Inno Setup marker open and listen for graceful shutdown requests
    // from the installer/uninstaller (works even when hidden in the system tray).
    private static Mutex? _installerMutex;
    private static EventWaitHandle? _shutdownEvent;
    private static RegisteredWaitHandle? _shutdownWait;
    private static readonly object _pendingNotificationGate = new();
    private static (string ChatId, string? DeviceId, long Through)? _pendingNotificationActivation;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, args) => WriteStartupFailure(args.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, args) => WriteStartupFailure(args.ExceptionObject as Exception);
    }

    private static void WriteStartupFailure(Exception? exception)
    {
        try
        {
            var directory=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"micaGO");
            Directory.CreateDirectory(directory);
            File.AppendAllText(Path.Combine(directory,"startup-crash.log"),$"{DateTimeOffset.Now:O}\r\n{exception}\r\n\r\n");
        }
        catch { }
    }

    internal static void ReportStartupFailure(Exception exception) => WriteStartupFailure(exception);

    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        var dispatcher = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        _dispatcher = dispatcher;
#if MICAGO_VISUAL_CHECK
        VisualCheck.Run();
#else
        var current = AppInstance.GetCurrent();
        current.Activated += (_, _) => dispatcher.TryEnqueue(() =>
        {
            if (!_isExiting && (MainWindow is not null || _connectionWindow is not null))
                ShowCurrentWindow();
        });

        var primary = AppInstance.FindOrRegisterForKey("micaGO");
        if (!primary.IsCurrent)
        {
            try
            {
                AllowSetForegroundWindow(primary.ProcessId);
                await primary.RedirectActivationToAsync(current.GetActivatedEventArgs());
            }
            catch (Exception exception)
            {
                WriteStartupFailure(exception);
            }
            finally
            {
                Exit();
            }
            return;
        }

        _installerMutex = new Mutex(false, "micaGO.App.Running");
        RegisterInstallerShutdownSignal(dispatcher);
        await LaunchAsync();
#endif
    }

    private static async Task LaunchAsync()
    {
        try
        {
            await AppServices.Current.Cache.InitializeAsync();
            await AppServices.Current.ClearRejectedContentAsync();
            await LoadNotificationPreferencesAsync();
            AppServices.Current.Connection.CredentialRejected += OnCredentialRejected;
            AppServices.Current.Notifications.ChatActivated += OnNotificationChatActivated;
            AppServices.Current.Notifications.ReplyRequested += OnNotificationReplyRequested;
            AppServices.Current.Notifications.MarkReadRequested += OnNotificationMarkReadRequested;
            AppServices.Current.Notifications.Register();
            if (await AppServices.Current.Cache.GetSettingAsync(SettingKeys.Tray) == "true") await SetTrayEnabledAsync(true);
            // An already-paired PC goes straight to the chat window (which
            // finishes the reconnect in the background) — the pairing window
            // only appears when nothing is saved or the restore fails.
            var paired = false;
            try { paired = await AppServices.Current.Connection.HasSavedProfileAsync(); }
            catch { }
            if (paired) ShowMainWindow();
            else ShowConnectionWindow();
        }
        catch (Exception exception)
        {
            WriteStartupFailure(exception);
            ShowConnectionWindow();
        }
    }

    private static void OnCredentialRejected(object? sender, EventArgs args)
    {
        var window = MainWindow ?? (Window?)_connectionWindow;
        lock (_pendingNotificationGate) _pendingNotificationActivation = null;
        window?.DispatcherQueue.TryEnqueue(async () =>
        {
            if (!AppServices.Current.Connection.TokenRejected) return;
            // Remove history and any open media/settings surface before showing pairing.
            if (MainWindow?.Content is FrameworkElement content) content.Visibility = Visibility.Collapsed;
            AppServices.Current.Notifications.Enabled = false;
            UpdateTrayContacts([]);
            try
            {
                if (MainWindow is MainWindow main) await main.StopRejectedSessionAsync();
                MicaGo.App.Controls.MessageBubble.ClearPrivateMedia();
                MicaGo.App.Services.MediaGalleryCache.Clear();
                Ui.ClearAvatarCache();
                await AppServices.Current.Notifications.DismissAllAsync();
                await AppServices.Current.ClearRejectedContentAsync(rejected: true);
            }
            catch (Exception error) { WriteStartupFailure(error); }
            if (_connectionWindow is null) ShowConnectionWindow();
        });
    }

    private static async Task LoadNotificationPreferencesAsync()
    {
        var services = AppServices.Current;
        var notificationsEnabled = await services.Cache.GetSettingAsync(SettingKeys.Notifications) != "false";
        services.Notifications.Enabled = notificationsEnabled && !services.Connection.TokenRejected;
        services.Notifications.ShowMessageText = await services.Cache.GetSettingAsync(SettingKeys.NotificationPreview) != "false";
        var language = await services.Cache.GetSettingAsync(SettingKeys.Language);
        if (!string.IsNullOrWhiteSpace(language)) services.Localization.SetLanguage(language);
        services.Notifications.HiddenBodyText = services.Localization["newMessage"];
    }

    private static void OnNotificationReplyRequested(object? sender, (string ChatId, string DeviceId, string Text, long Through) reply)
    {
        _dispatcher?.TryEnqueue(async () =>
        {
            var services = AppServices.Current;
            var result = MicaGo.Infrastructure.Connection.NotificationReplyResult.Failed;
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(35));
                if (!services.Connection.IsConnected) await services.Connection.TryRestoreAsync(timeout.Token);
                result = await new MicaGo.Infrastructure.Connection.NotificationReplySender(() => services.Connection.Api, () => services.Connection.Profile?.DeviceId)
                    .SendAsync(reply.ChatId, reply.DeviceId, reply.Text, timeout.Token);
            }
            catch { }
            if (result == MicaGo.Infrastructure.Connection.NotificationReplyResult.Sent) await services.Notifications.DismissChatThroughAsync(reply.ChatId, reply.Through);
            else services.Notifications.ShowReplyStatus(reply.ChatId, services.Localization[result == MicaGo.Infrastructure.Connection.NotificationReplyResult.Pending ? "notificationReplyPending" : result == MicaGo.Infrastructure.Connection.NotificationReplyResult.Rejected ? "notificationReplyRejected" : "notificationReplyFailed"]);
        });
    }

    private static void OnNotificationMarkReadRequested(object? sender, (string ChatId, string DeviceId, long Through) request)
    {
        _dispatcher?.TryEnqueue(async () =>
        {
            var services = AppServices.Current;
            if (services.Connection.TokenRejected) return;
            var currentDeviceId = services.Connection.Profile?.DeviceId;
            if (string.IsNullOrEmpty(currentDeviceId) || !string.Equals(request.DeviceId, currentDeviceId, StringComparison.Ordinal))
                return;
            var through = request.Through > 0 ? request.Through : DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            try
            {
                await services.Cache.AdvanceReadWatermarkAsync(request.ChatId, through);
                await services.Notifications.DismissChatThroughAsync(request.ChatId, through);
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
                if (!services.Connection.IsConnected) await services.Connection.TryRestoreAsync(timeout.Token);
                await services.ReadState.MarkViewedAsync(new Dictionary<string, long> { [request.ChatId] = through }, timeout.Token);
            }
            catch { }
        });
    }

    private static void OnNotificationChatActivated(object? sender, (string ChatId, string? DeviceId, long Through) notification)
    {
        lock (_pendingNotificationGate) _pendingNotificationActivation = notification;
        var dispatcher = MainWindow?.DispatcherQueue ?? _connectionWindow?.DispatcherQueue ?? _dispatcher;
        dispatcher?.TryEnqueue(async () =>
        {
            if (MainWindow is MainWindow main)
            {
                ShowCurrentWindow();
                if (main.IsShellReady) await TryConsumePendingNotificationActivationAsync(main.ShellPage);
            }
            else if (_connectionWindow is not null)
            {
                ShowCurrentWindow();
            }
        });
    }

    internal static async Task<bool> TryConsumePendingNotificationActivationAsync(MicaGo.App.Views.ShellPage shellPage)
    {
        (string ChatId, string? DeviceId, long Through)? pending;
        lock (_pendingNotificationGate)
        {
            pending = _pendingNotificationActivation;
            _pendingNotificationActivation = null;
        }
        if (pending is not { } notification) return false;
        var currentDeviceId = AppServices.Current.Connection.Profile?.DeviceId;
        if (!string.IsNullOrEmpty(notification.DeviceId) &&
            !string.Equals(notification.DeviceId, currentDeviceId, StringComparison.Ordinal))
        {
            return false;
        }
        long? through = !string.IsNullOrEmpty(notification.DeviceId) && notification.Through > 0
            ? notification.Through
            : null;
        await shellPage.OpenChatAsync(notification.ChatId, through);
        return true;
    }

    public static bool ShouldHideWindowOnClose => !_switchingWindows && !_isExiting && _tray is not null;

    public static async Task SetTrayEnabledAsync(bool enabled)
    {
        await AppServices.Current.Cache.InitializeAsync();
        if (enabled && _tray is null)
        {
            try
            {
                var tray = new TrayIconService(Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.ico"));
                tray.OpenRequested += (_, _) => ShowCurrentWindow();
                tray.ExitRequested += (_, _) => _ = ExitFromTrayAsync();
                tray.ContactRequested += async (_, contact) => { ShowCurrentWindow(); if (MainWindow is MainWindow main) await main.OpenChatAsync(contact.Id); };
                _tray = tray;
                await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Tray, "true");
            }
            catch (Exception exception)
            {
                _tray?.Dispose();
                _tray = null;
                WriteStartupFailure(exception);
                await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Tray, "false");
            }
        }
        else if (!enabled)
        {
            _tray?.Dispose();
            _tray = null;
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Tray, "false");
        }
    }

    public static void UpdateTrayContacts(IEnumerable<TrayContact> contacts) => _tray?.UpdateRecentContacts(contacts);

    public static void HideWindow(Window window)
    {
        if (window is MainWindow main) main.NotifyHiddenToTray();
        ShowWindow(WinRT.Interop.WindowNative.GetWindowHandle(window), 0);
    }

    private static void ShowCurrentWindow()
    {
        var window = MainWindow ?? (Window?)_connectionWindow;
        if (window is null) { ShowConnectionWindow(); return; }
        var handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
        ShowWindow(handle, 9);
        window.Activate();
        SetForegroundWindow(handle);
        if (window is MainWindow main) main.NotifyShownFromTray();
    }

    private static void RegisterInstallerShutdownSignal(Microsoft.UI.Dispatching.DispatcherQueue dispatcher)
    {
        try
        {
            _shutdownEvent = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\micaGO.App.Shutdown");
            _shutdownWait = ThreadPool.RegisterWaitForSingleObject(
                _shutdownEvent,
                static (state, timedOut) =>
                {
                    if (timedOut || state is not Microsoft.UI.Dispatching.DispatcherQueue queue) return;
                    queue.TryEnqueue(RequestGracefulExit);
                },
                dispatcher,
                Timeout.Infinite,
                executeOnlyOnce: true);
        }
        catch { }
    }

    internal static void RequestGracefulExit() => _ = ExitFromTrayAsync();

    private static async Task ExitFromTrayAsync()
    {
        if (_isExiting) return;
        _isExiting = true;
        _shutdownWait?.Unregister(null); _shutdownWait = null;
        _shutdownEvent?.Dispose(); _shutdownEvent = null;
        _tray?.Dispose(); _tray = null;
        try
        {
            if (MainWindow is MainWindow main) await main.ShutdownAsync();
        }
        catch (Exception error)
        {
            WriteStartupFailure(error);
        }
        MainWindow?.Close();
        _connectionWindow?.Close();
        DisposeServices();
        _installerMutex?.Dispose(); _installerMutex = null;
        Current.Exit();
    }

    /// <summary>Opens the chat window and closes the pairing window, if any.</summary>
    public static void ShowMainWindow()
    {
        _switchingWindows = true;
        try
        {
            if (AppServices.Current.Connection.TokenRejected) return;
            _ = LoadNotificationPreferencesAsync();
            var window = new MainWindow();
            window.Closed += OnHostWindowClosed;
            MainWindow = window;
            window.Activate();
            var pairing = _connectionWindow;
            _connectionWindow = null;
            pairing?.Close();
        }
        finally
        {
            _switchingWindows = false;
        }
    }

    /// <summary>Opens the pairing window and closes the chat window, if any.</summary>
    public static void ShowConnectionWindow()
    {
        lock (_pendingNotificationGate) _pendingNotificationActivation = null;
        _switchingWindows = true;
        try
        {
            var window = new ConnectionWindow();
            window.Closed += OnHostWindowClosed;
            _connectionWindow = window;
            window.Activate();
            var main = MainWindow;
            MainWindow = null!;
            main?.Close();
        }
        finally
        {
            _switchingWindows = false;
        }
    }

    private static void OnHostWindowClosed(object sender, WindowEventArgs args)
    {
        // Only dispose when the user really closed the last window — not when
        // we are swapping between the pairing window and the chat window.
        if (_switchingWindows)
        {
            return;
        }
        DisposeServices();
    }

    private static void DisposeServices(){if(_servicesDisposed)return;_servicesDisposed=true;AppServices.Current.Dispose();}

    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(uint processId);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr window, int command);
}

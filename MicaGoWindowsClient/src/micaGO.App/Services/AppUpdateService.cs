using System.Diagnostics;
using System.Globalization;
using System.Net.Http;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MicaGo.Core.Models;
using Windows.System;

namespace MicaGo.App.Services;

/// <summary>
/// Shared update state, persistence, and native WinUI update dialog for the
/// Windows client, mirroring the Flutter client's update flow.
/// </summary>
public static class AppUpdateService
{
    private const string AutoCheckKey = "settings.autoCheckUpdates";
    private const string LastCheckAtKey = "settings.lastUpdateCheckAt";
    private const string CachedResultKey = "settings.cachedUpdateResult";
    private const string SkippedVersionKey = "settings.skippedUpdateVersion";

    private static readonly TimeSpan AutoUpdateCheckInterval = TimeSpan.FromHours(24);
    private static readonly HttpClient CheckHttpClient = new() { Timeout = TimeSpan.FromSeconds(10) };
    private static readonly HttpClient DownloadHttpClient = new() { Timeout = Timeout.InfiniteTimeSpan };

    private static int _quietStarted;
    private static bool _loadedFromCache;
    private static bool _bannerDismissedInSession;
    private static bool _dialogOpen;

    public static UpdateCheckResult? LatestResult { get; private set; }
    public static string? SkippedVersion { get; private set; }
    public static bool Checking { get; private set; }

    public static string CurrentVersion =>
        typeof(AppUpdateService).Assembly.GetName().Version?.ToString(3) ?? "0.0.0";

    public static bool HasAvailableUpdate =>
        LatestResult is { IsUpdateAvailable: true, HasPlatformAsset: true };

    public static bool HasUnignoredUpdate =>
        HasAvailableUpdate &&
        !string.Equals(LatestResult!.LatestVersion, SkippedVersion, StringComparison.OrdinalIgnoreCase);

    public static bool ShouldShowBanner =>
        HasUnignoredUpdate && !_bannerDismissedInSession;

    public static event EventHandler? StateChanged;

    private static void NotifyStateChanged() => StateChanged?.Invoke(null, EventArgs.Empty);

    public static async Task EnsureLoadedAsync()
    {
        if (_loadedFromCache) return;
        _loadedFromCache = true;
        try
        {
            var cache = AppServices.Current.Cache;
            var current = CurrentVersion;
            var skipped = await cache.GetSettingAsync(SkippedVersionKey);
            if (!string.IsNullOrWhiteSpace(skipped) && UpdateCheck.IsNewer(skipped, current))
            {
                SkippedVersion = skipped.Trim();
            }
            else
            {
                SkippedVersion = null;
            }
            var rawCached = await cache.GetSettingAsync(CachedResultKey);
            if (!string.IsNullOrWhiteSpace(rawCached))
            {
                LatestResult = UpdateCheck.FromCacheJson(rawCached, current);
            }
            CleanupStaleUpdateFiles();
            NotifyStateChanged();
        }
        catch { }
    }

    public static async Task CheckQuietlyAsync()
    {
        if (Interlocked.Exchange(ref _quietStarted, 1) != 0) return;
        await EnsureLoadedAsync();
        try
        {
            var cache = AppServices.Current.Cache;
            if (await cache.GetSettingAsync(AutoCheckKey) == "false") return;
            var rawLast = await cache.GetSettingAsync(LastCheckAtKey);
            var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            if (long.TryParse(rawLast, NumberStyles.Integer, CultureInfo.InvariantCulture, out var lastMs) &&
                nowMs - lastMs < (long)AutoUpdateCheckInterval.TotalMilliseconds)
            {
                NotifyStateChanged();
                return;
            }
            await RunCheckCoreAsync(manual: false);
        }
        catch { }
    }

    public static async Task<UpdateCheckResult> CheckManuallyAsync()
    {
        await EnsureLoadedAsync();
        return await RunCheckCoreAsync(manual: true);
    }

    private static async Task<UpdateCheckResult> RunCheckCoreAsync(bool manual)
    {
        if (Checking) return LatestResult ?? UpdateCheckResult.Unknown;
        Checking = true;
        NotifyStateChanged();
        try
        {
            var previousVersion = LatestResult?.LatestVersion;
            var result = await UpdateCheck.FetchAsync(CheckHttpClient, CurrentVersion);
            if (manual || result.Status != UpdateCheckStatus.Unknown || LatestResult is null)
            {
                LatestResult = result;
            }
            if (result.Status != UpdateCheckStatus.Unknown)
            {
                var cache = AppServices.Current.Cache;
                var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                await cache.SetSettingAsync(LastCheckAtKey, nowMs.ToString(CultureInfo.InvariantCulture));
                await cache.SetSettingAsync(CachedResultKey, UpdateCheck.ToCacheJson(result));
                if (result.IsUpdateAvailable &&
                    !string.Equals(result.LatestVersion, previousVersion, StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(result.LatestVersion, SkippedVersion, StringComparison.OrdinalIgnoreCase))
                {
                    _bannerDismissedInSession = false;
                }
            }
            return result;
        }
        finally
        {
            Checking = false;
            NotifyStateChanged();
        }
    }

    public static void DismissBannerForSession()
    {
        if (_bannerDismissedInSession) return;
        _bannerDismissedInSession = true;
        NotifyStateChanged();
    }

    public static async Task SkipVersionAsync(string version)
    {
        var trimmed = version.Trim();
        if (string.IsNullOrEmpty(trimmed)) return;
        SkippedVersion = trimmed;
        _bannerDismissedInSession = true;
        try { await AppServices.Current.Cache.SetSettingAsync(SkippedVersionKey, trimmed); } catch { }
        NotifyStateChanged();
    }

    public static async Task ShowUpdateDialogAsync(XamlRoot xamlRoot, UpdateCheckResult? result = null)
    {
        var target = result ?? LatestResult;
        if (_dialogOpen || target is null || !target.IsUpdateAvailable) return;
        _dialogOpen = true;

        var l = AppServices.Current.Localization;
        var current = CurrentVersion;
        var latest = target.LatestVersion ?? string.Empty;
        CancellationTokenSource? downloadCts = null;
        var downloading = false;

        var versionBadge = new Border
        {
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(10, 4, 10, 4),
            HorizontalAlignment = HorizontalAlignment.Left,
            Background = TryResource<Brush>("ControlFillColorSecondaryBrush"),
            Child = new TextBlock
            {
                Text = string.Format(l["updateVersionDiff"], current, latest),
                FontWeight = FontWeights.SemiBold,
            },
        };

        var panel = new StackPanel { Spacing = 10, MinWidth = 380 };
        panel.Children.Add(versionBadge);

        var sizeText = UpdateCheck.FormatByteSize(target.AssetSizeBytes);
        var assetMeta = string.Join(" · ", new[] { target.AssetName, sizeText }.Where(s => !string.IsNullOrWhiteSpace(s)));
        if (!string.IsNullOrWhiteSpace(assetMeta))
        {
            panel.Children.Add(new TextBlock
            {
                Text = assetMeta,
                FontSize = 12,
                Foreground = TryResource<Brush>("TextFillColorSecondaryBrush"),
            });
        }

        if (!target.HasPlatformAsset)
        {
            panel.Children.Add(new TextBlock
            {
                Text = l["updateAssetUnavailable"],
                TextWrapping = TextWrapping.Wrap,
                FontSize = 12,
                Foreground = TryResource<Brush>("SystemFillColorCriticalBrush"),
            });
        }

        panel.Children.Add(new TextBlock
        {
            Text = l["updateReleaseNotes"],
            FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(0, 4, 0, 0),
        });

        var notesScroll = new ScrollViewer
        {
            MaxHeight = 220,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = new Border
            {
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(12),
                Background = TryResource<Brush>("LayerFillColorDefaultBrush"),
                Child = new TextBlock
                {
                    Text = target.ReleaseNotes ?? l["updateNoReleaseNotes"],
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = true,
                    FontSize = 12,
                },
            },
        };
        panel.Children.Add(notesScroll);

        var statusText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Visibility = Visibility.Collapsed,
        };
        var progressBar = new ProgressBar
        {
            Minimum = 0,
            Maximum = 100,
            IsIndeterminate = true,
            Visibility = Visibility.Collapsed,
        };
        var openReleaseLink = new HyperlinkButton
        {
            Content = l["updateOpen"],
            Padding = new Thickness(0, 2, 0, 2),
        };
        openReleaseLink.Click += async (_, _) =>
        {
            try { await Launcher.LaunchUriAsync(new Uri(target.ReleaseUrl)); } catch { }
        };

        panel.Children.Add(statusText);
        panel.Children.Add(progressBar);
        panel.Children.Add(openReleaseLink);

        var dialog = new ContentDialog
        {
            XamlRoot = xamlRoot,
            Title = l["updateDialogTitle"],
            Content = panel,
            PrimaryButtonText = target.CanDirectDownload ? l["updateDownloadInstall"] : l["updateOpen"],
            SecondaryButtonText = l["updateSkipVersion"],
            CloseButtonText = l["updateLater"],
            DefaultButton = ContentDialogButton.Primary,
        };

        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            if (downloading)
            {
                args.Cancel = true;
                return;
            }
            if (!target.CanDirectDownload)
            {
                DismissBannerForSession();
                try { await Launcher.LaunchUriAsync(new Uri(target.ReleaseUrl)); } catch { }
                return;
            }

            args.Cancel = true;
            var deferral = args.GetDeferral();
            downloading = true;
            downloadCts = new CancellationTokenSource();
            dialog.IsPrimaryButtonEnabled = false;
            dialog.IsSecondaryButtonEnabled = false;
            dialog.CloseButtonText = l["cancel"];
            statusText.Foreground = TryResource<Brush>("AccentTextFillColorPrimaryBrush");
            statusText.Text = l["updateDownloadingUnknown"];
            statusText.Visibility = Visibility.Visible;
            progressBar.IsIndeterminate = true;
            progressBar.Visibility = Visibility.Visible;

            try
            {
                var safeName = Path.GetFileName(target.AssetName!);
                var updatesDir = Path.Combine(Path.GetTempPath(), "micaGO-updates");
                var destination = Path.Combine(updatesDir, safeName);
                var progress = new Progress<(long Received, long? Total)>(update =>
                {
                    if (update.Total is > 0)
                    {
                        var pct = (int)Math.Clamp(update.Received * 100 / update.Total.Value, 0, 100);
                        progressBar.IsIndeterminate = false;
                        progressBar.Value = pct;
                        statusText.Text = update.Received >= update.Total.Value
                            ? l["updateVerifying"]
                            : string.Format(l["updateDownloading"], pct);
                    }
                    else
                    {
                        progressBar.IsIndeterminate = true;
                        statusText.Text = l["updateDownloadingUnknown"];
                    }
                });

                var installerPath = await UpdateCheck.DownloadAndVerifyAsync(
                    DownloadHttpClient,
                    target,
                    destination,
                    current,
                    progress,
                    downloadCts.Token);

                DismissBannerForSession();
                Process.Start(new ProcessStartInfo(installerPath) { UseShellExecute = true });
                downloading = false;
                deferral.Complete();
                dialog.Hide();
                App.RequestGracefulExit();
                return;
            }
            catch (OperationCanceledException)
            {
                downloading = false;
                deferral.Complete();
                dialog.Hide();
                return;
            }
            catch (UpdateDownloadException ex)
            {
                statusText.Foreground = TryResource<Brush>("SystemFillColorCriticalBrush");
                statusText.Text = ex.Code == "checksum_mismatch"
                    ? l["updateChecksumFailed"]
                    : l["updateDownloadFailed"];
                progressBar.Visibility = Visibility.Collapsed;
            }
            catch
            {
                statusText.Foreground = TryResource<Brush>("SystemFillColorCriticalBrush");
                statusText.Text = l["updateDownloadFailed"];
                progressBar.Visibility = Visibility.Collapsed;
            }
            finally
            {
                downloading = false;
                dialog.IsPrimaryButtonEnabled = true;
                dialog.IsSecondaryButtonEnabled = true;
                dialog.CloseButtonText = l["updateLater"];
                downloadCts?.Dispose();
                downloadCts = null;
            }
            deferral.Complete();
        };

        dialog.SecondaryButtonClick += async (_, _) =>
        {
            if (!string.IsNullOrEmpty(latest))
                await SkipVersionAsync(latest);
        };

        dialog.CloseButtonClick += (_, _) =>
        {
            if (downloading)
            {
                downloadCts?.Cancel();
            }
            else
            {
                DismissBannerForSession();
            }
        };

        try
        {
            await dialog.ShowAsync();
        }
        finally
        {
            downloadCts?.Cancel();
            downloadCts?.Dispose();
            _dialogOpen = false;
        }
    }

    private static T? TryResource<T>(string key) where T : class =>
        Application.Current.Resources.TryGetValue(key, out var value) ? value as T : null;

    private static void CleanupStaleUpdateFiles()
    {
        try
        {
            var dir = Path.Combine(Path.GetTempPath(), "micaGO-updates");
            if (!Directory.Exists(dir)) return;
            var cutoff = DateTime.UtcNow.AddDays(-3);
            foreach (var file in Directory.EnumerateFiles(dir))
            {
                var info = new FileInfo(file);
                if (file.EndsWith(".part", StringComparison.OrdinalIgnoreCase) || info.LastWriteTimeUtc < cutoff)
                {
                    try { info.Delete(); } catch { }
                }
            }
        }
        catch { }
    }
}

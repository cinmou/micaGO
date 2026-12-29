using System.Collections.Concurrent;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.App.Views;
using MicaGo.Core.Utilities;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;

namespace MicaGo.App.Services;

/// <summary>
/// Shared in-memory thumbnail LRU, LIFO viewport-first loading gate, local compact
/// JPEG grid thumbnail generator, and recent conversation details index cache.
/// </summary>
internal static class MediaGalleryCache
{
    private const uint GridThumbMaxEdge = 320;

    private static readonly LruCache<string, BitmapImage> GridBitmaps = new(256, StringComparer.OrdinalIgnoreCase);
    private static readonly LruCache<string, BitmapImage> ReplyBitmaps = new(128, StringComparer.OrdinalIgnoreCase);
    private static readonly LruCache<string, BitmapImage> FaviconBitmaps = new(128, StringComparer.OrdinalIgnoreCase);
    private static readonly LruCache<string, CachedDetailsSnapshot> DetailsSnapshots = new(10, StringComparer.OrdinalIgnoreCase);
    private static readonly object SubscribeGate = new();
    private static bool _subscribedHiddenChanges;

    private static readonly LifoSlotGate PreviewSlots = new(maxConcurrency: 6);
    private static readonly SemaphoreSlim EncodeGate = new(2, 2);
    private static readonly ConcurrentDictionary<string, byte> EncodingInFlight = new(StringComparer.OrdinalIgnoreCase);

    public static BitmapImage? TryGetGridBitmap(string attachmentId) =>
        AppServices.Current.Media.AccessAllowed && !string.IsNullOrEmpty(attachmentId) && GridBitmaps.TryGet(attachmentId, out var bitmap)
            ? bitmap
            : null;

    public static void PutGridBitmap(string attachmentId, BitmapImage bitmap)
    {
        if (AppServices.Current.Media.AccessAllowed && !string.IsNullOrEmpty(attachmentId))
            GridBitmaps.Set(attachmentId, bitmap);
    }

    public static BitmapImage? TryGetReplyBitmap(string attachmentId)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(attachmentId)) return null;
        if (ReplyBitmaps.TryGet(attachmentId, out var reply)) return reply;
        return GridBitmaps.TryGet(attachmentId, out var grid) ? grid : null;
    }

    public static void PutReplyBitmap(string attachmentId, BitmapImage bitmap)
    {
        if (AppServices.Current.Media.AccessAllowed && !string.IsNullOrEmpty(attachmentId))
            ReplyBitmaps.Set(attachmentId, bitmap);
    }

    public static BitmapImage? TryGetFaviconBitmap(string origin) =>
        AppServices.Current.Media.AccessAllowed && !string.IsNullOrEmpty(origin) && FaviconBitmaps.TryGet(origin, out var bitmap)
            ? bitmap
            : null;

    public static void PutFaviconBitmap(string origin, BitmapImage bitmap)
    {
        if (AppServices.Current.Media.AccessAllowed && !string.IsNullOrEmpty(origin))
            FaviconBitmaps.Set(origin, bitmap);
    }

    public static Task<IDisposable> AcquirePreviewSlotAsync(CancellationToken cancellationToken) =>
        PreviewSlots.WaitAsync(cancellationToken);

    public static void EnsureGridThumbnailInBackground(string attachmentId, string sourcePath)
    {
        if (string.IsNullOrEmpty(attachmentId) || string.IsNullOrEmpty(sourcePath)) return;
        if (sourcePath.EndsWith(".grid", StringComparison.OrdinalIgnoreCase)) return;
        if (!AppServices.Current.Media.AccessAllowed) return;
        try
        {
            if (AppServices.Current.Media.TryGetGridThumbnailPath(attachmentId) is not null) return;
        }
        catch { return; }

        if (!EncodingInFlight.TryAdd(attachmentId, 0)) return;
        _ = Task.Run(async () =>
        {
            var entered = false;
            try
            {
                await EncodeGate.WaitAsync().ConfigureAwait(false);
                entered = true;
                if (!AppServices.Current.Media.AccessAllowed) return;
                if (AppServices.Current.Media.TryGetGridThumbnailPath(attachmentId) is not null) return;
                var file = await StorageFile.GetFileFromPathAsync(sourcePath);
                using var input = await file.OpenAsync(FileAccessMode.Read);
                var decoder = await BitmapDecoder.CreateAsync(input);
                var srcWidth = decoder.OrientedPixelWidth;
                var srcHeight = decoder.OrientedPixelHeight;
                if (srcWidth == 0 || srcHeight == 0) return;

                var scale = Math.Min(1.0, (double)GridThumbMaxEdge / Math.Max(srcWidth, srcHeight));
                var dstWidth = Math.Max(1u, (uint)Math.Round(srcWidth * scale));
                var dstHeight = Math.Max(1u, (uint)Math.Round(srcHeight * scale));

                var transform = new BitmapTransform
                {
                    ScaledWidth = dstWidth,
                    ScaledHeight = dstHeight,
                    InterpolationMode = BitmapInterpolationMode.Fant,
                };
                var pixelData = await decoder.GetPixelDataAsync(
                    BitmapPixelFormat.Bgra8,
                    BitmapAlphaMode.Ignore,
                    transform,
                    ExifOrientationMode.RespectExifOrientation,
                    ColorManagementMode.DoNotColorManage);
                var rawPixels = pixelData.DetachPixelData();

                using var mem = new InMemoryRandomAccessStream();
                var props = new BitmapPropertySet
                {
                    ["ImageQuality"] = new BitmapTypedValue(0.80f, Windows.Foundation.PropertyType.Single),
                };
                var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, mem, props);
                encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, dstWidth, dstHeight, 96, 96, rawPixels);
                await encoder.FlushAsync();

                var bytes = new byte[mem.Size];
                mem.Seek(0);
                await mem.ReadAsync(bytes.AsBuffer(), (uint)bytes.Length, InputStreamOptions.None);
                if (AppServices.Current.Media.AccessAllowed)
                {
                    await AppServices.Current.Media.SaveGridThumbnailAsync(attachmentId, bytes).ConfigureAwait(false);
                }
            }
            catch { }
            finally
            {
                if (entered) EncodeGate.Release();
                EncodingInFlight.TryRemove(attachmentId, out _);
            }
        });
    }

    public static string RouteKey(IReadOnlyList<string> routes) =>
        string.Join("|", routes.Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(r => r, StringComparer.OrdinalIgnoreCase));

    public static CachedDetailsSnapshot? TryGetDetails(string routeKey)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(routeKey)) return null;
        EnsureSubscribed();
        return DetailsSnapshots.TryGet(routeKey, out var snapshot) ? snapshot : null;
    }

    public static void SaveDetails(string routeKey, CachedDetailsSnapshot snapshot)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(routeKey)) return;
        EnsureSubscribed();
        DetailsSnapshots.Set(routeKey, snapshot);
    }

    public static void InvalidateDetails() => DetailsSnapshots.Clear();

    public static void Clear()
    {
        GridBitmaps.Clear();
        ReplyBitmaps.Clear();
        FaviconBitmaps.Clear();
        FaviconService.ClearNegativeCache();
        InvalidateDetails();
    }

    private static void EnsureSubscribed()
    {
        if (_subscribedHiddenChanges) return;
        lock (SubscribeGate)
        {
            if (_subscribedHiddenChanges) return;
            _subscribedHiddenChanges = true;
            AppServices.Current.MessagePreferences.Changed += (_, _) => InvalidateDetails();
        }
    }

    private sealed class LifoSlotGate(int maxConcurrency)
    {
        private readonly object _gate = new();
        private readonly LinkedList<TaskCompletionSource<IDisposable>> _waiters = [];
        private int _active;

        public Task<IDisposable> WaitAsync(CancellationToken cancellationToken)
        {
            if (cancellationToken.IsCancellationRequested)
                return Task.FromCanceled<IDisposable>(cancellationToken);

            TaskCompletionSource<IDisposable> tcs;
            LinkedListNode<TaskCompletionSource<IDisposable>> node;
            lock (_gate)
            {
                if (_active < maxConcurrency)
                {
                    _active++;
                    return Task.FromResult<IDisposable>(new Lease(this));
                }
                tcs = new TaskCompletionSource<IDisposable>(TaskCreationOptions.RunContinuationsAsynchronously);
                node = _waiters.AddLast(tcs);
            }

            if (cancellationToken.CanBeCanceled)
            {
                var registration = cancellationToken.Register(() =>
                {
                    var removed = false;
                    lock (_gate)
                    {
                        if (node.List == _waiters)
                        {
                            _waiters.Remove(node);
                            removed = true;
                        }
                    }
                    if (removed) tcs.TrySetCanceled(cancellationToken);
                });
                _ = tcs.Task.ContinueWith(_ => registration.Dispose(), TaskScheduler.Default);
            }
            return tcs.Task;
        }

        private void Release()
        {
            TaskCompletionSource<IDisposable>? next = null;
            lock (_gate)
            {
                while (_waiters.Last is { } tail)
                {
                    _waiters.RemoveLast();
                    if (!tail.Value.Task.IsCompleted)
                    {
                        next = tail.Value;
                        break;
                    }
                }
                if (next is null) _active--;
            }
            if (next is not null && !next.TrySetResult(new Lease(this)))
            {
                Release();
            }
        }

        private sealed class Lease(LifoSlotGate owner) : IDisposable
        {
            private int _released;
            public void Dispose()
            {
                if (Interlocked.Exchange(ref _released, 1) == 0) owner.Release();
            }
        }
    }
}

internal sealed record CachedPageCursor(string? Cursor, bool More, IReadOnlyCollection<string> Cursors);

internal sealed record CachedDetailsSnapshot(
    DetailsMediaItem[] Media,
    DetailsFileItem[] Files,
    DetailsLinkItem[] Links,
    Dictionary<string, CachedPageCursor> Pages,
    int LocalOffset,
    bool LocalMore);

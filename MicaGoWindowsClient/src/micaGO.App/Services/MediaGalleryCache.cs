using System.Collections.Concurrent;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.App.Views;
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
    private const int GridBitmapLimit = 256;
    private const int ReplyBitmapLimit = 128;
    private const int FaviconBitmapLimit = 128;
    private const int DetailsSnapshotLimit = 10;
    private const uint GridThumbMaxEdge = 320;

    private static readonly object BitmapGate = new();
    private static readonly Dictionary<string, (BitmapImage Bitmap, LinkedListNode<string> Node)> GridBitmaps = new(StringComparer.OrdinalIgnoreCase);
    private static readonly LinkedList<string> GridBitmapLru = [];
    private static readonly Dictionary<string, (BitmapImage Bitmap, LinkedListNode<string> Node)> ReplyBitmaps = new(StringComparer.OrdinalIgnoreCase);
    private static readonly LinkedList<string> ReplyBitmapLru = [];
    private static readonly Dictionary<string, (BitmapImage Bitmap, LinkedListNode<string> Node)> FaviconBitmaps = new(StringComparer.OrdinalIgnoreCase);
    private static readonly LinkedList<string> FaviconBitmapLru = [];

    private static readonly object DetailsGate = new();
    private static readonly Dictionary<string, (CachedDetailsSnapshot Snapshot, LinkedListNode<string> Node)> DetailsSnapshots = new(StringComparer.OrdinalIgnoreCase);
    private static readonly LinkedList<string> DetailsLru = [];
    private static bool _subscribedHiddenChanges;

    private static readonly LifoSlotGate PreviewSlots = new(maxConcurrency: 6);
    private static readonly SemaphoreSlim EncodeGate = new(2, 2);
    private static readonly ConcurrentDictionary<string, byte> EncodingInFlight = new(StringComparer.OrdinalIgnoreCase);

    public static BitmapImage? TryGetGridBitmap(string attachmentId)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(attachmentId)) return null;
        lock (BitmapGate)
        {
            if (!GridBitmaps.TryGetValue(attachmentId, out var entry)) return null;
            GridBitmapLru.Remove(entry.Node);
            GridBitmapLru.AddLast(entry.Node);
            return entry.Bitmap;
        }
    }

    public static void PutGridBitmap(string attachmentId, BitmapImage bitmap)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(attachmentId)) return;
        lock (BitmapGate)
        {
            if (GridBitmaps.TryGetValue(attachmentId, out var existing))
            {
                GridBitmapLru.Remove(existing.Node);
                GridBitmapLru.AddLast(existing.Node);
                GridBitmaps[attachmentId] = (bitmap, existing.Node);
                return;
            }
            var node = GridBitmapLru.AddLast(attachmentId);
            GridBitmaps[attachmentId] = (bitmap, node);
            while (GridBitmaps.Count > GridBitmapLimit && GridBitmapLru.First is { } oldest)
            {
                GridBitmapLru.RemoveFirst();
                GridBitmaps.Remove(oldest.Value);
            }
        }
    }

    public static BitmapImage? TryGetReplyBitmap(string attachmentId)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(attachmentId)) return null;
        lock (BitmapGate)
        {
            if (ReplyBitmaps.TryGetValue(attachmentId, out var replyEntry))
            {
                ReplyBitmapLru.Remove(replyEntry.Node);
                ReplyBitmapLru.AddLast(replyEntry.Node);
                return replyEntry.Bitmap;
            }
            if (GridBitmaps.TryGetValue(attachmentId, out var gridEntry))
            {
                GridBitmapLru.Remove(gridEntry.Node);
                GridBitmapLru.AddLast(gridEntry.Node);
                return gridEntry.Bitmap;
            }
            return null;
        }
    }

    public static void PutReplyBitmap(string attachmentId, BitmapImage bitmap)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(attachmentId)) return;
        lock (BitmapGate)
        {
            if (ReplyBitmaps.TryGetValue(attachmentId, out var existing))
            {
                ReplyBitmapLru.Remove(existing.Node);
                ReplyBitmapLru.AddLast(existing.Node);
                ReplyBitmaps[attachmentId] = (bitmap, existing.Node);
                return;
            }
            var node = ReplyBitmapLru.AddLast(attachmentId);
            ReplyBitmaps[attachmentId] = (bitmap, node);
            while (ReplyBitmaps.Count > ReplyBitmapLimit && ReplyBitmapLru.First is { } oldest)
            {
                ReplyBitmapLru.RemoveFirst();
                ReplyBitmaps.Remove(oldest.Value);
            }
        }
    }

    public static BitmapImage? TryGetFaviconBitmap(string origin)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(origin)) return null;
        lock (BitmapGate)
        {
            if (!FaviconBitmaps.TryGetValue(origin, out var entry)) return null;
            FaviconBitmapLru.Remove(entry.Node);
            FaviconBitmapLru.AddLast(entry.Node);
            return entry.Bitmap;
        }
    }

    public static void PutFaviconBitmap(string origin, BitmapImage bitmap)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(origin)) return;
        lock (BitmapGate)
        {
            if (FaviconBitmaps.TryGetValue(origin, out var existing))
            {
                FaviconBitmapLru.Remove(existing.Node);
                FaviconBitmapLru.AddLast(existing.Node);
                FaviconBitmaps[origin] = (bitmap, existing.Node);
                return;
            }
            var node = FaviconBitmapLru.AddLast(origin);
            FaviconBitmaps[origin] = (bitmap, node);
            while (FaviconBitmaps.Count > FaviconBitmapLimit && FaviconBitmapLru.First is { } oldest)
            {
                FaviconBitmapLru.RemoveFirst();
                FaviconBitmaps.Remove(oldest.Value);
            }
        }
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
        lock (DetailsGate)
        {
            if (!DetailsSnapshots.TryGetValue(routeKey, out var entry)) return null;
            DetailsLru.Remove(entry.Node);
            DetailsLru.AddLast(entry.Node);
            return entry.Snapshot;
        }
    }

    public static void SaveDetails(string routeKey, CachedDetailsSnapshot snapshot)
    {
        if (!AppServices.Current.Media.AccessAllowed || string.IsNullOrEmpty(routeKey)) return;
        EnsureSubscribed();
        lock (DetailsGate)
        {
            if (DetailsSnapshots.TryGetValue(routeKey, out var existing))
            {
                DetailsLru.Remove(existing.Node);
                DetailsLru.AddLast(existing.Node);
                DetailsSnapshots[routeKey] = (snapshot, existing.Node);
                return;
            }
            var node = DetailsLru.AddLast(routeKey);
            DetailsSnapshots[routeKey] = (snapshot, node);
            while (DetailsSnapshots.Count > DetailsSnapshotLimit && DetailsLru.First is { } oldest)
            {
                DetailsLru.RemoveFirst();
                DetailsSnapshots.Remove(oldest.Value);
            }
        }
    }

    public static void InvalidateDetails()
    {
        lock (DetailsGate)
        {
            DetailsSnapshots.Clear();
            DetailsLru.Clear();
        }
    }

    public static void Clear()
    {
        lock (BitmapGate)
        {
            GridBitmaps.Clear();
            GridBitmapLru.Clear();
            ReplyBitmaps.Clear();
            ReplyBitmapLru.Clear();
            FaviconBitmaps.Clear();
            FaviconBitmapLru.Clear();
        }
        FaviconService.ClearNegativeCache();
        InvalidateDetails();
    }

    private static void EnsureSubscribed()
    {
        if (_subscribedHiddenChanges) return;
        lock (DetailsGate)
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

using System.Runtime.InteropServices;

namespace MicaGo.App.Services;

/// <summary>
/// Manages the Windows taskbar overlay red dot via Win32 <c>ITaskbarList3::SetOverlayIcon</c>.
/// Fails silently if the shell taskbar interface is unavailable.
/// </summary>
public sealed class TaskbarBadgeService : IDisposable
{
    private static readonly Guid TaskbarListClsid = new("56FDF344-FD6D-11d0-958A-006097C9A090");
    private const int IconSize = 32;
    private const uint DibRgbColors = 0;

    private readonly IntPtr _hwnd;
    private ITaskbarList3? _taskbar;
    private IntPtr _badgeIcon;
    private bool _hasUnread;
    private string? _description;
    private bool _disposed;

    public TaskbarBadgeService(IntPtr hwnd)
    {
        _hwnd = hwnd;
    }

    public void SetUnread(bool hasUnread, string? description = null)
    {
        if (_disposed || _hwnd == IntPtr.Zero) return;
        if (_hasUnread == hasUnread && string.Equals(_description, description, StringComparison.Ordinal)) return;
        _hasUnread = hasUnread;
        _description = description;
        ApplyCurrent();
    }

    public void Reapply()
    {
        if (_disposed || _hwnd == IntPtr.Zero) return;
        ApplyCurrent();
    }

    private void ApplyCurrent()
    {
        try
        {
            var taskbar = EnsureTaskbar();
            if (taskbar is null) return;
            if (_hasUnread)
            {
                if (_badgeIcon == IntPtr.Zero) _badgeIcon = CreateRedDotIcon();
                if (_badgeIcon == IntPtr.Zero) return;
                taskbar.SetOverlayIcon(_hwnd, _badgeIcon, _description);
            }
            else
            {
                taskbar.SetOverlayIcon(_hwnd, IntPtr.Zero, null);
            }
        }
        catch
        {
            // Shell overlay badges are best-effort; never disrupt window lifecycle.
        }
    }

    private ITaskbarList3? EnsureTaskbar()
    {
        if (_taskbar is not null) return _taskbar;
        var type = Type.GetTypeFromCLSID(TaskbarListClsid);
        if (type is null) return null;
        if (Activator.CreateInstance(type) is not ITaskbarList3 taskbar) return null;
        if (taskbar.HrInit() < 0)
        {
            Marshal.ReleaseComObject(taskbar);
            return null;
        }
        _taskbar = taskbar;
        return _taskbar;
    }

    private static IntPtr CreateRedDotIcon()
    {
        var pixels = RenderRedDotBgra(IconSize);
        var screenDc = GetDC(IntPtr.Zero);
        IntPtr colorBitmap = IntPtr.Zero;
        IntPtr maskBitmap = IntPtr.Zero;
        try
        {
            var info = new BitmapInfo
            {
                Header = new BitmapInfoHeader
                {
                    Size = (uint)Marshal.SizeOf<BitmapInfoHeader>(),
                    Width = IconSize,
                    Height = -IconSize, // top-down DIB
                    Planes = 1,
                    BitCount = 32,
                    Compression = 0,
                },
            };
            colorBitmap = CreateDIBSection(screenDc, ref info, DibRgbColors, out var bits, IntPtr.Zero, 0);
            if (colorBitmap == IntPtr.Zero || bits == IntPtr.Zero) return IntPtr.Zero;
            Marshal.Copy(pixels, 0, bits, pixels.Length);

            maskBitmap = CreateBitmap(IconSize, IconSize, 1, 1, IntPtr.Zero);
            if (maskBitmap == IntPtr.Zero) return IntPtr.Zero;

            var iconInfo = new IconInfo
            {
                IsIcon = true,
                HotspotX = 0,
                HotspotY = 0,
                MaskBitmap = maskBitmap,
                ColorBitmap = colorBitmap,
            };
            return CreateIconIndirect(ref iconInfo);
        }
        finally
        {
            if (colorBitmap != IntPtr.Zero) DeleteObject(colorBitmap);
            if (maskBitmap != IntPtr.Zero) DeleteObject(maskBitmap);
            if (screenDc != IntPtr.Zero) ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    private static byte[] RenderRedDotBgra(int size)
    {
        var pixels = new byte[size * size * 4];
        var center = (size - 1) / 2.0;
        const double outerRadius = 13.5;
        const double innerRadius = 10.6;
        const double feather = 1.1;

        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var dx = x - center;
                var dy = y - center;
                var dist = Math.Sqrt(dx * dx + dy * dy);
                if (dist >= outerRadius + feather) continue;

                var outerAlpha = Clamp01((outerRadius + feather - dist) / (2.0 * feather));
                var innerBlend = Clamp01((innerRadius + feather - dist) / (2.0 * feather));

                // Blend #FF3B30 red dot inside a subtle white ring for crisp contrast on light and dark taskbars.
                var r = 255.0 * (1.0 - innerBlend) + 255.0 * innerBlend;
                var g = 255.0 * (1.0 - innerBlend) + 59.0 * innerBlend;
                var b = 255.0 * (1.0 - innerBlend) + 48.0 * innerBlend;

                var offset = (y * size + x) * 4;
                pixels[offset + 0] = (byte)Math.Clamp(Math.Round(b * outerAlpha), 0, 255);
                pixels[offset + 1] = (byte)Math.Clamp(Math.Round(g * outerAlpha), 0, 255);
                pixels[offset + 2] = (byte)Math.Clamp(Math.Round(r * outerAlpha), 0, 255);
                pixels[offset + 3] = (byte)Math.Clamp(Math.Round(outerAlpha * 255.0), 0, 255);
            }
        }
        return pixels;
    }

    private static double Clamp01(double value) => value < 0.0 ? 0.0 : value > 1.0 ? 1.0 : value;

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try
        {
            if (_taskbar is not null && _hwnd != IntPtr.Zero)
                _taskbar.SetOverlayIcon(_hwnd, IntPtr.Zero, null);
        }
        catch { }
        if (_badgeIcon != IntPtr.Zero)
        {
            DestroyIcon(_badgeIcon);
            _badgeIcon = IntPtr.Zero;
        }
        if (_taskbar is not null)
        {
            try { Marshal.ReleaseComObject(_taskbar); }
            catch { }
            _taskbar = null;
        }
    }

    [ComImport]
    [Guid("EA1AFB91-9E28-4B86-90E9-9E9F8A5EEFAF")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ITaskbarList3
    {
        [PreserveSig] int HrInit();
        [PreserveSig] int AddTab(IntPtr hwnd);
        [PreserveSig] int DeleteTab(IntPtr hwnd);
        [PreserveSig] int ActivateTab(IntPtr hwnd);
        [PreserveSig] int SetActiveAlt(IntPtr hwnd);
        [PreserveSig] int MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fullscreen);
        [PreserveSig] int SetProgressValue(IntPtr hwnd, ulong completed, ulong total);
        [PreserveSig] int SetProgressState(IntPtr hwnd, int flags);
        [PreserveSig] int RegisterTab(IntPtr hwndTab, IntPtr hwndMdi);
        [PreserveSig] int UnregisterTab(IntPtr hwndTab);
        [PreserveSig] int SetTabOrder(IntPtr hwndTab, IntPtr hwndInsertBefore);
        [PreserveSig] int SetTabActive(IntPtr hwndTab, IntPtr hwndMdi, uint reserved);
        [PreserveSig] int ThumbBarAddButtons(IntPtr hwnd, uint count, IntPtr buttons);
        [PreserveSig] int ThumbBarUpdateButtons(IntPtr hwnd, uint count, IntPtr buttons);
        [PreserveSig] int ThumbBarSetImageList(IntPtr hwnd, IntPtr imageList);
        [PreserveSig] int SetOverlayIcon(IntPtr hwnd, IntPtr icon, [MarshalAs(UnmanagedType.LPWStr)] string? description);
        [PreserveSig] int SetThumbnailTooltip(IntPtr hwnd, [MarshalAs(UnmanagedType.LPWStr)] string? tip);
        [PreserveSig] int SetThumbnailClip(IntPtr hwnd, IntPtr clip);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfoHeader
    {
        public uint Size;
        public int Width;
        public int Height;
        public ushort Planes;
        public ushort BitCount;
        public uint Compression;
        public uint SizeImage;
        public int XPelsPerMeter;
        public int YPelsPerMeter;
        public uint ClrUsed;
        public uint ClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfo
    {
        public BitmapInfoHeader Header;
        public uint Color0;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IconInfo
    {
        [MarshalAs(UnmanagedType.Bool)] public bool IsIcon;
        public int HotspotX;
        public int HotspotY;
        public IntPtr MaskBitmap;
        public IntPtr ColorBitmap;
    }

    [DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateDIBSection(IntPtr hdc, ref BitmapInfo pbmi, uint usage, out IntPtr ppvBits, IntPtr hSection, uint offset);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateBitmap(int width, int height, uint planes, uint bitsPerPixel, IntPtr bits);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr hObject);
    [DllImport("user32.dll")] private static extern IntPtr CreateIconIndirect(ref IconInfo iconInfo);
    [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr hIcon);
}

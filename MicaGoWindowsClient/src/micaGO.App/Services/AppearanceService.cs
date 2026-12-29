using System.Security.Cryptography;
using System.Text;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Storage;
using Windows.UI;
using Microsoft.UI.Xaml.Media;

namespace MicaGo.App.Services;

public sealed class AppearanceService(LocalCacheStore cache)
{
    private const string BackgroundKey = SettingKeys.AppearanceChatBackground;
    private const string BubbleModeKey = SettingKeys.AppearanceBubbleMode;
    private const string BubbleColorKey = SettingKeys.AppearanceBubbleColor;
    private const string TwemojiFlagsKey = SettingKeys.AppearanceTwemojiFlags;
    private const string BackgroundStretchKey = SettingKeys.AppearanceChatBackgroundStretch;
    private const string AvatarKeyPrefix = SettingKeys.AppearanceAvatarPrefix;
    private const string HideUnsupportedKey = SettingKeys.DisplayHideUnsupported;
    private const string MergeSystemKey = SettingKeys.DisplayMergeSystem;
    private const string MergeTapbacksKey = SettingKeys.DisplayMergeTapbacks;
    private const string EffectHintsKey = SettingKeys.DisplayEffectHints;
    private const string DebugChatsKey = SettingKeys.DisplayDebugChats;
    private readonly Dictionary<string, string> _customAvatars = new(StringComparer.OrdinalIgnoreCase);
    private bool _initialized;

    public event EventHandler? AppearanceChanged;
    public event EventHandler? DisplayOptionsChanged;

    public string? ChatBackgroundPath { get; private set; }
    public Stretch ChatBackgroundStretch { get; private set; } = Stretch.UniformToFill;
    public bool BubbleFollowsSystem { get; private set; } = true;
    public Color BubbleColor { get; private set; } = Color.FromArgb(0xFF, 0x0A, 0x84, 0xFF);
    public bool TwemojiFlagsEnabled { get; private set; }
    public MessageDisplayOptions DisplayOptions { get; private set; } = MessageDisplayOptions.Default;

    /// <summary>W-UI8: bubble colour presets — the Flutter client's theme colours.</summary>
    public static IReadOnlyList<(string Key, Color Color)> BubbleColorPresets { get; } =
    [
        ("micago", Color.FromArgb(0xFF, 0x00, 0x7A, 0xFF)),
        ("bicao", Color.FromArgb(0xFF, 0x2E, 0x7D, 0x32)),
        ("wisteria", Color.FromArgb(0xFF, 0x7E, 0x6B, 0xAE)),
        ("citrus", Color.FromArgb(0xFF, 0xE6, 0x51, 0x00)),
        ("inkWash", Color.FromArgb(0xFF, 0x2E, 0x2E, 0x2E)),
        ("paleGold", Color.FromArgb(0xFF, 0xB8, 0x9B, 0x5E)),
        ("wineRed", Color.FromArgb(0xFF, 0x8B, 0x1E, 0x3F)),
        ("blueGreen", Color.FromArgb(0xFF, 0x1F, 0x6F, 0x6A)),
        ("indigo", Color.FromArgb(0xFF, 0x2F, 0x3A, 0x73)),
        ("peachBlossom", Color.FromArgb(0xFF, 0xE8, 0x89, 0xA8)),
        ("witheredGrass", Color.FromArgb(0xFF, 0x9C, 0x8A, 0x4F)),
        ("amber", Color.FromArgb(0xFF, 0xB8, 0x79, 0x2B)),
    ];

    public async Task InitializeAsync(bool forceReload = false)
    {
        if (_initialized && !forceReload) return;
        await cache.InitializeAsync();
        var allSettings = await cache.GetAllSettingsAsync();
        ChatBackgroundPath = allSettings.GetValueOrDefault(BackgroundKey);
        ChatBackgroundStretch = allSettings.GetValueOrDefault(BackgroundStretchKey) switch
        {
            "None" => Stretch.None,
            "Fill" => Stretch.Fill,
            "Uniform" => Stretch.Uniform,
            _ => Stretch.UniformToFill
        };
        BubbleFollowsSystem = !string.Equals(allSettings.GetValueOrDefault(BubbleModeKey), "custom", StringComparison.Ordinal);
        if (TryParseColor(allSettings.GetValueOrDefault(BubbleColorKey), out var color)) BubbleColor = color;
        // Windows ships no flag glyphs at all (regional indicators render as
        // bare letters), so the Twemoji flag fallback defaults to ON; the
        // toggle remains an opt-out.
        TwemojiFlagsEnabled = !string.Equals(allSettings.GetValueOrDefault(TwemojiFlagsKey), "false", StringComparison.Ordinal);
        DisplayOptions = new MessageDisplayOptions(
            HideUnsupportedRows: !string.Equals(allSettings.GetValueOrDefault(HideUnsupportedKey), "false", StringComparison.Ordinal),
            MergeConsecutiveSystem: !string.Equals(allSettings.GetValueOrDefault(MergeSystemKey), "false", StringComparison.Ordinal),
            MergeTapbacks: !string.Equals(allSettings.GetValueOrDefault(MergeTapbacksKey), "false", StringComparison.Ordinal),
            ShowEffectHints: !string.Equals(allSettings.GetValueOrDefault(EffectHintsKey), "false", StringComparison.Ordinal),
            ShowDebugChats: string.Equals(allSettings.GetValueOrDefault(DebugChatsKey), "true", StringComparison.Ordinal));
        _customAvatars.Clear();
        foreach (var (key, value) in allSettings)
        {
            if (key.StartsWith(AvatarKeyPrefix, StringComparison.Ordinal) && !string.IsNullOrWhiteSpace(value) && File.Exists(value))
                _customAvatars[key[AvatarKeyPrefix.Length..]] = value;
        }
        _initialized = true;
    }

    public string? GetCustomAvatarPath(string conversationKey)
    {
        if (string.IsNullOrWhiteSpace(conversationKey)) return null;
        return _customAvatars.TryGetValue(conversationKey, out var path) && File.Exists(path) ? path : null;
    }

    public async Task SetCustomAvatarAsync(string conversationKey, byte[] png)
    {
        await InitializeAsync();
        ArgumentException.ThrowIfNullOrWhiteSpace(conversationKey);
        var directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO", "appearance", "avatars");
        Directory.CreateDirectory(directory);
        var hash = Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(conversationKey.Trim().ToLowerInvariant())))[..24];
        // A new URI prevents WinUI from reusing an earlier crop from the image cache.
        var destination = Path.Combine(directory, $"{hash}.{Guid.NewGuid():N}.png");
        var oldPath = GetCustomAvatarPath(conversationKey);
        try
        {
            await File.WriteAllBytesAsync(destination, png);
            await cache.SetSettingAsync(AvatarKeyPrefix + conversationKey, destination);
        }
        catch
        {
            TryDeleteAvatar(destination);
            throw;
        }
        _customAvatars[conversationKey] = destination;
        TryDeleteAvatar(oldPath);
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task ClearCustomAvatarAsync(string conversationKey)
    {
        await InitializeAsync();
        if (string.IsNullOrWhiteSpace(conversationKey)) return;
        await cache.SetSettingAsync(AvatarKeyPrefix + conversationKey, string.Empty);
        _customAvatars.Remove(conversationKey, out var oldPath);
        TryDeleteAvatar(oldPath);
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    private static void TryDeleteAvatar(string? oldPath)
    {
        if (!string.IsNullOrWhiteSpace(oldPath) && File.Exists(oldPath))
        {
            var avatarsRoot = Path.GetFullPath(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO", "appearance", "avatars"));
            if (Path.GetFullPath(oldPath).StartsWith(avatarsRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            {
                try { File.Delete(oldPath); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }

    public async Task SetDisplayOptionsAsync(MessageDisplayOptions options)
    {
        await InitializeAsync();
        if (DisplayOptions == options) return;
        DisplayOptions = options;
        await cache.SetSettingsAsync([
            new KeyValuePair<string, string>(HideUnsupportedKey, options.HideUnsupportedRows ? "true" : "false"),
            new KeyValuePair<string, string>(MergeSystemKey, options.MergeConsecutiveSystem ? "true" : "false"),
            new KeyValuePair<string, string>(MergeTapbacksKey, options.MergeTapbacks ? "true" : "false"),
            new KeyValuePair<string, string>(EffectHintsKey, options.ShowEffectHints ? "true" : "false"),
            new KeyValuePair<string, string>(DebugChatsKey, options.ShowDebugChats ? "true" : "false"),
        ]);
        DisplayOptionsChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task SetChatBackgroundAsync(string sourcePath)
    {
        await InitializeAsync();
        var extension = Path.GetExtension(sourcePath).ToLowerInvariant();
        var directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO", "appearance");
        Directory.CreateDirectory(directory);
        var destination = Path.Combine(directory, "chat-background" + extension);
        foreach (var oldFile in Directory.EnumerateFiles(directory, "chat-background.*"))
        {
            if (!string.Equals(oldFile, destination, StringComparison.OrdinalIgnoreCase)) File.Delete(oldFile);
        }
        if (!string.Equals(Path.GetFullPath(sourcePath), Path.GetFullPath(destination), StringComparison.OrdinalIgnoreCase)) File.Copy(sourcePath, destination, true);
        ChatBackgroundPath = destination;
        await cache.SetSettingAsync(BackgroundKey, destination);
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task SetChatBackgroundStretchAsync(Stretch stretch)
    {
        await InitializeAsync();
        if (stretch is not (Stretch.None or Stretch.Fill or Stretch.Uniform or Stretch.UniformToFill))
            throw new ArgumentOutOfRangeException(nameof(stretch));
        ChatBackgroundStretch = stretch;
        await cache.SetSettingAsync(BackgroundStretchKey, stretch.ToString());
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task ClearChatBackgroundAsync()
    {
        await InitializeAsync();
        var oldPath = ChatBackgroundPath;
        ChatBackgroundPath = null;
        await cache.SetSettingAsync(BackgroundKey, string.Empty);
        if (!string.IsNullOrWhiteSpace(oldPath) && File.Exists(oldPath))
        {
            var appearanceDirectory = Path.GetFullPath(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO", "appearance"));
            var fullPath = Path.GetFullPath(oldPath);
            if (fullPath.StartsWith(appearanceDirectory + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) File.Delete(fullPath);
        }
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task SetBubbleFollowsSystemAsync(bool followsSystem)
    {
        await InitializeAsync();
        BubbleFollowsSystem = followsSystem;
        await cache.SetSettingAsync(BubbleModeKey, followsSystem ? "system" : "custom");
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task SetBubbleColorAsync(Color color)
    {
        await InitializeAsync();
        BubbleColor = Color.FromArgb(0xFF, color.R, color.G, color.B);
        await cache.SetSettingAsync(BubbleColorKey, $"#{BubbleColor.R:X2}{BubbleColor.G:X2}{BubbleColor.B:X2}");
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public async Task SetTwemojiFlagsEnabledAsync(bool enabled)
    {
        await InitializeAsync();
        TwemojiFlagsEnabled = enabled;
        await cache.SetSettingAsync(TwemojiFlagsKey, enabled ? "true" : "false");
        AppearanceChanged?.Invoke(this, EventArgs.Empty);
    }

    public static bool ShouldUseDarkText(Color color)
        => MicaGo.Core.Models.TextContrast.UseDarkText(color.R, color.G, color.B);

    private static bool TryParseColor(string? value, out Color color)
    {
        color = default;
        if (string.IsNullOrWhiteSpace(value)) return false;
        var text = value.Trim().TrimStart('#');
        if (text.Length != 6 || !uint.TryParse(text, System.Globalization.NumberStyles.HexNumber, null, out var raw)) return false;
        color = Color.FromArgb(0xFF, (byte)(raw >> 16), (byte)(raw >> 8), (byte)raw);
        return true;
    }
}

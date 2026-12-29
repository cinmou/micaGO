using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using MicaGo.App.Services;
using MicaGo.Core.Models;
using MicaGo.Core.Utilities;
using Windows.Storage;
using Windows.Storage.Streams;

namespace MicaGo.App.Controls;

/// <summary>
/// One chat row. Rendering rules mirror the Flutter client: media renders as
/// bubble-less blocks above the text bubble (captioned media = two visual
/// siblings), big-emoji and sticker-only messages drop the bubble entirely,
/// the sender label sits above the bubble and the delivery footer below it.
/// Every property is reset on each bind so ListView container recycling can
/// never leak state between rows.
/// </summary>
public sealed partial class MessageBubble : UserControl
{
    private const double MediaMaxWidth = 276;
    private const double MediaMaxHeight = 306;
    private const double StickerMaxSize = 180;
    private const int ThumbnailCacheLimit = 96;
    private static readonly LruCache<string, BitmapImage> ThumbnailCache = new(ThumbnailCacheLimit, StringComparer.OrdinalIgnoreCase);

    // Transient invisible-ink state, reset when another chat is opened.
    private static readonly HashSet<string> RevealedInkKeys = [];

    /// <summary>Raised when a reply preview is tapped; payload is the target message guid.</summary>
    public static event EventHandler<string>? ReplyJumpRequested;
    public static event EventHandler<Message>? RetryRequested;
    private void FailedMessage_Tapped(object sender,TappedRoutedEventArgs e)
    {
        if(_message is{IsPending:true,DeliveryState:MessageDeliveryState.Failed} message){e.Handled=true;RetryRequested?.Invoke(this,message);}
    }

    /// <summary>Raised when a full-screen send effect should play; payload is the effect id.</summary>
    public static event EventHandler<string>? ScreenEffectRequested;
    /// <summary>Raised when a media/audio tile is tapped so the host can supply merged chat routes.</summary>
    public static event EventHandler<(Message Message, Attachment Attachment)>? MediaViewerRequested;

    private static event EventHandler? AppearanceChanged;
    private bool _customColorsApplied;

    public static void RefreshAppearance() => AppearanceChanged?.Invoke(null, EventArgs.Empty);

    /// <summary>Clears transient per-thread effect state when another chat opens.</summary>
    public static void ClearPrivateMedia()
    {
        ThumbnailCache.Clear();
        Ui.ClearAvatarCache();
        ResetTransientState();
    }

    public static void ResetTransientState()
    {
        RevealedInkKeys.Clear();
    }

    private Message? _message;

    public static readonly DependencyProperty MessageProperty = DependencyProperty.Register(
        nameof(Message),
        typeof(Message),
        typeof(MessageBubble),
        new PropertyMetadata(null, OnMessageChanged));

    public Message? Message
    {
        get => (Message?)GetValue(MessageProperty);
        set => SetValue(MessageProperty, value);
    }

    public event Windows.Foundation.TypedEventHandler<FrameworkElement, ContextMenuEventArgs>? MessageContextRequested;

    public MessageBubble()
    {
        InitializeComponent();
        // RichTextBlock owns a native text menu; route context gestures to the
        // same message commands as the rest of the row without disabling selection.
        BodyText.ContextMenuOpening += (_, args) => {
            if (MessageContextRequested is null) return;
            args.Handled = true;
            MessageContextRequested.Invoke(BodyText, args);
        };
        DataContextChanged += OnDataContextChanged;
        SizeChanged += (_, args) =>
        {
            if (args.NewSize.Width <= 0) return;
            var target = Math.Min(560.0, Math.Max(220.0, args.NewSize.Width * 0.76));
            if (Math.Abs(ContentColumn.MaxWidth - target) > 2.0) ContentColumn.MaxWidth = target;
        };
        Loaded += (_, _) => AppearanceChanged += OnAppearanceChanged;
        Unloaded += (_, _) => AppearanceChanged -= OnAppearanceChanged;
        ActualThemeChanged += (_, _) =>
        {
            if (_message is { } message && !message.IsSeparator && !message.IsPresentationSystem && MediaPanel.Children.Count > 0)
            {
                var body = MessageSemantics.VisibleText(message.Text);
                BuildMediaPanel(message, !message.IsRetracted && message.Media.Count > 0, body.Length > 0);
            }
        };
    }

    private void OnAppearanceChanged(object? sender, EventArgs e)
    {
        if (_message is not { } message || message.IsSeparator || message.IsPresentationSystem) return;
        var body = MessageSemantics.VisibleText(message.Text);
        ApplyReply(message);
        ApplyBubble(message, body, body.Length > 0, !message.IsRetracted && message.Media.Count > 0, message.IsOutgoing);
    }

    private void OnDataContextChanged(FrameworkElement sender, DataContextChangedEventArgs args)
    {
        // Standalone uses can still bind a Message directly. Timeline rows use
        // the Message dependency property so their stable wrapper remains the
        // ListView item across send confirmation and footer changes.
        if (args.NewValue is Message message) Message = message;
    }

    private static void OnMessageChanged(DependencyObject sender, DependencyPropertyChangedEventArgs args)
    {
        if (sender is MessageBubble bubble && args.NewValue is Message message)
            bubble.ApplyMessage(message);
    }

    private void ApplyMessage(Message message)
    {

        var previous = _message;
        var isSameRow = previous?.PresentationKey == message.PresentationKey;
        var mediaUnchanged = isSameRow && previous is not null && previous.Media.SequenceEqual(message.Media);
        var linkUnchanged = isSameRow && previous is not null
            && string.Equals(previous.Text, message.Text, StringComparison.Ordinal)
            && previous.Media.SequenceEqual(message.Media);
        _message = message;

        if (message.IsSeparator)
        {
            SeparatorChip.Visibility = Visibility.Visible;
            SeparatorText.Text = message.SeparatorLabel ?? string.Empty;
            SystemText.Visibility = Visibility.Collapsed;
            MessageRow.Visibility = Visibility.Collapsed;
            Root.Margin = new Thickness(0);
            return;
        }

        SeparatorChip.Visibility = Visibility.Collapsed;

        if (message.IsPresentationSystem)
        {
            SystemText.Visibility = Visibility.Visible;
            SystemText.Text = (message.GroupTitle ?? "Conversation updated")
                + (message.MergedSystemCount > 1 ? $" · {message.MergedSystemCount}" : string.Empty);
            MessageRow.Visibility = Visibility.Collapsed;
            Root.Margin = new Thickness(0, 4, 0, 4);
            return;
        }

        SystemText.Visibility = Visibility.Collapsed;
        MessageRow.Visibility = Visibility.Visible;
        Root.Margin = new Thickness(
            0,
            message.CompactWithPrevious ? 1 : 4,
            0,
            message.CompactWithNext ? 1 : 4);

        var outgoing = message.IsOutgoing;
        var body = MessageSemantics.VisibleText(message.Text);
        var hasBody = body.Length > 0;
        var hasMedia = !message.IsRetracted && message.Media.Count > 0;

        // A same-key assignment is an in-place state update (delivery, reaction,
        // grouping, etc.), not a recycled container. Resetting its visual state
        // here makes an already-visible bubble flash.
        if (!isSameRow)
        {
            ResetTransientVisuals();
        }
        ApplyDirection(outgoing);
        ApplySenderRow(message, outgoing);
        ApplyReply(message);
        if (!mediaUnchanged || previous is null || previous.Text != message.Text
            || previous.IsOutgoing != message.IsOutgoing || previous.IsBigEmoji != message.IsBigEmoji
            || previous.ShowBubbleTail != message.ShowBubbleTail
            || (previous.Reactions?.Count ?? 0) != (message.Reactions?.Count ?? 0))
            ApplyBubble(message, body, hasBody, hasMedia, outgoing);
        if (!mediaUnchanged)
        {
            BuildMediaPanel(message, hasMedia, hasBody);
        }
        if (!linkUnchanged)
        {
            ApplyLinkPreview(message, body);
        }
        if (!isSameRow || previous is null || previous.IsOutgoing != message.IsOutgoing
            || !(previous.Reactions ?? []).SequenceEqual(message.Reactions ?? []))
            ApplyReactions(message, outgoing);
        ApplyEffectAndFooter(message, outgoing);
        ApplyPendingOverlays(message);
        ApplyInvisibleInk(message);
        ApplyTimestampToolTip(message);
    }

    /// <summary>Recycled containers must never keep a previous row's animation state.</summary>
    private void ResetTransientVisuals()
    {
        BubbleTransform.ScaleX = 1;
        BubbleTransform.ScaleY = 1;
        BubbleTransform.Rotation = 0;
        BubbleTransform.TranslateY = 0;
        ContentColumn.Opacity = 1;
        FooterText.Opacity = 1;
    }

    private void ApplyDirection(bool outgoing)
    {
        var side = outgoing ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        ContentColumn.HorizontalAlignment = side;
        BubbleStack.HorizontalAlignment = side;
        Bubble.HorizontalAlignment = side;
        MediaPanel.HorizontalAlignment = side;
        ReplyPanel.HorizontalAlignment = side;
        EffectRow.HorizontalAlignment = side;
        FooterText.HorizontalAlignment = side;
        FooterText.TextAlignment = outgoing ? TextAlignment.Right : TextAlignment.Left;
    }

    private void ApplySenderRow(Message message, bool outgoing)
    {
        AvatarColumn.Width = new GridLength(message.ReserveSenderAvatarSpace ? 28 : 0);

        var senderName = message.SenderName ?? message.SenderIdentity ?? string.Empty;
        var showLabel = !outgoing && message.ShowSenderLabel && !string.IsNullOrWhiteSpace(senderName);
        SenderText.Text = senderName;
        SenderText.Visibility = showLabel ? Visibility.Visible : Visibility.Collapsed;

        SenderAvatar.Visibility = message.ShowSenderAvatar ? Visibility.Visible : Visibility.Collapsed;
        SenderAvatar.DisplayName = senderName;
        SenderAvatar.ProfilePicture = message.ShowSenderAvatar ? Ui.Image(message.SenderAvatarPath) : null;
    }

    private void ApplyReply(Message message)
    {
        var hasReply = !string.IsNullOrWhiteSpace(message.ReplyPreview);
        ReplyPanel.Visibility = hasReply ? Visibility.Visible : Visibility.Collapsed;
        if (hasReply)
        {
            FlagEmojiTextRenderer.SetText(ReplyText, message.ReplyPreview!, ReplyText.FontSize,
                AppServices.Current.Appearance.TwemojiFlagsEnabled);
        }
        else if (ReplyText.Blocks.Count > 0)
        {
            ReplyText.Blocks.Clear();
        }

        var media = hasReply ? message.ReplyAttachment : null;
        if (media is not null && (media.IsImage || media.IsVideo))
        {
            ReplyMediaBox.Visibility = Visibility.Visible;
            ReplyVideoBadge.Visibility = media.IsVideo ? Visibility.Visible : Visibility.Collapsed;
            if (MediaGalleryCache.TryGetReplyBitmap(media.Id) is { } cached)
            {
                ReplyMediaImage.Source = cached;
            }
            else
            {
                ReplyMediaImage.Source = null;
                _ = LoadReplyMediaAsync(message, media);
            }
        }
        else
        {
            ReplyMediaImage.Source = null;
            ReplyVideoBadge.Visibility = Visibility.Collapsed;
            ReplyMediaBox.Visibility = Visibility.Collapsed;
        }
    }

    private async Task LoadReplyMediaAsync(Message message, Attachment attachment)
    {
        if (!AppServices.Current.Media.AccessAllowed) return;
        try
        {
            var api = AppServices.Current.Connection.Api;
            var path = AppServices.Current.Media.TryGetThumbnailPath(attachment.Id, includeGrid: true);
            if (path is null)
            {
                if (api is null) return;
                path = await AppServices.Current.Media.GetThumbnailAsync(api, attachment.Id, includeGrid: true);
            }
            if (_message?.PresentationKey != message.PresentationKey) return;
            var file = await StorageFile.GetFileFromPathAsync(path);
            using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
            if (_message?.PresentationKey != message.PresentationKey) return;
            var bitmap = new BitmapImage
            {
                DecodePixelWidth = 96,
                DecodePixelType = DecodePixelType.Logical,
            };
            await bitmap.SetSourceAsync(stream);
            if (!AppServices.Current.Media.AccessAllowed) return;
            MediaGalleryCache.PutReplyBitmap(attachment.Id, bitmap);
            MediaGalleryCache.EnsureGridThumbnailInBackground(attachment.Id, path);
            if (_message?.PresentationKey == message.PresentationKey &&
                string.Equals(_message.ReplyAttachment?.Id, attachment.Id, StringComparison.OrdinalIgnoreCase))
            {
                ReplyMediaImage.Source = bitmap;
            }
        }
        catch { }
    }

    private void ApplyBubble(Message message, string body, bool hasBody, bool hasMedia, bool outgoing)
    {
        // ThemeResource setters follow the element's actual theme, including
        // an app theme override. Application-level lookups can return the OS theme.
        if (_customColorsApplied)
        {
            Bubble.ClearValue(Border.BackgroundProperty);
            BodyText.ClearValue(RichTextBlock.ForegroundProperty);
            _customColorsApplied = false;
        }
        VisualStateManager.GoToState(this, message.IsBigEmoji ? "EmojiOnly"
            : outgoing ? AppServices.Current.Appearance.BubbleFollowsSystem ? "Sent" : "CustomColor"
            : "Received", false);
        Bubble.Visibility = hasBody ? Visibility.Visible : Visibility.Collapsed;
        if (!hasBody)
        {
            if (BodyText.Blocks.Count > 0) BodyText.Blocks.Clear();
            return;
        }
        if (message.IsBigEmoji)
        {
            Bubble.Padding = new Thickness(2, 6, 2, 6);
            Bubble.CornerRadius = new CornerRadius(0);
            var count = FlagEmojiSemantics.CountBigEmojis(body);
            BodyText.FontSize = count <= 1 ? 84 : count == 2 ? 64 : 52;
            BodyText.LineHeight = BodyText.FontSize * 1.1;
            FlagEmojiTextRenderer.SetText(BodyText, body, BodyText.FontSize,
                AppServices.Current.Appearance.TwemojiFlagsEnabled);
            return;
        }

        Bubble.Padding = new Thickness(12, 8, 12, 8);
        BodyText.FontSize = 14;
        BodyText.LineHeight = 20;
        // Like Flutter's painter: a reacted-to bubble keeps its tail even
        // mid-run, so the chip has an anchor.
        var tail = message.ShowBubbleTail || (message.Reactions?.Count ?? 0) > 0;
        if (outgoing)
        {
            var appearance = AppServices.Current.Appearance;
            if (!appearance.BubbleFollowsSystem)
            {
                _customColorsApplied = true;
                Bubble.Background = new SolidColorBrush(appearance.BubbleColor);
                BodyText.Foreground = new SolidColorBrush(
                    AppearanceService.ShouldUseDarkText(appearance.BubbleColor)
                        ? Windows.UI.Color.FromArgb(0xFF, 0x00, 0x00, 0x00)
                        : Windows.UI.Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF));
            }
            Bubble.CornerRadius = tail ? new CornerRadius(16, 16, 4, 16) : new CornerRadius(16);
        }
        else
        {
            Bubble.CornerRadius = tail ? new CornerRadius(16, 16, 16, 4) : new CornerRadius(16);
        }
        FlagEmojiTextRenderer.SetText(BodyText, body, BodyText.FontSize,
            AppServices.Current.Appearance.TwemojiFlagsEnabled);
    }

    // ----- media -----

    private void BuildMediaPanel(Message message, bool hasMedia, bool hasBody)
    {
        MediaPanel.Children.Clear();
        var side = message.IsOutgoing ? HorizontalAlignment.Right : HorizontalAlignment.Left;

        // An interactive iMessage-app balloon without text or media renders as
        // a bubble-less app card (Flutter's _InteractiveAppCard).
        if (!hasMedia && !hasBody && !string.IsNullOrWhiteSpace(message.BalloonBundleId))
        {
            var appCard = CreateCardTile(
                "\uECAA",
                InteractiveAppTitle(message.BalloonBundleId!),
                InteractiveMessageLabel(),
                onTap: null);
            appCard.HorizontalAlignment = side;
            MediaPanel.Children.Add(appCard);
            MediaPanel.Visibility = Visibility.Visible;
            return;
        }

        MediaPanel.Visibility = hasMedia ? Visibility.Visible : Visibility.Collapsed;
        if (!hasMedia)
        {
            return;
        }

        foreach (var attachment in message.Media)
        {
            var tile = CreateAttachmentTile(message, attachment);
            tile.HorizontalAlignment = side;
            MediaPanel.Children.Add(tile);
        }
    }

    private FrameworkElement CreateAttachmentTile(Message message, Attachment attachment)
    {
        if (attachment.IsStickerLike)
        {
            return CreateStickerTile(message, attachment);
        }
        if (attachment.IsImage || attachment.IsVideo)
        {
            return CreateVisualTile(message, attachment);
        }
        if (attachment.IsVoiceMessage || attachment.IsAudio)
        {
            return CreateCardTile(
                attachment.IsVoiceMessage ? "\uE767" : "\uE8D6",
                attachment.IsVoiceMessage ? VoiceMessageLabel() : attachment.FileName,
                ByteSizeFormatter.Format(attachment.Size),
                onTap: () => OpenInViewerAsync(message, attachment));
        }
        if (attachment.IsLocation)
        {
            return CreateCardTile("\uE707", SharedLocationLabel(), null,
                onTap: () => OpenLocationAsync(attachment));
        }
        if (attachment.IsLinkPreview)
        {
            return new LinkPreviewCard(attachment.FileName, compact: true);
        }
        return CreateCardTile("\uE8A5", attachment.FileName, ByteSizeFormatter.Format(attachment.Size),
            onTap: () => OpenFileAsync(attachment));
    }

    private FrameworkElement CreateStickerTile(Message message, Attachment attachment)
    {
        var image = new Image
        {
            MaxWidth = StickerMaxSize,
            MaxHeight = StickerMaxSize,
            Stretch = Stretch.Uniform,
            HorizontalAlignment = HorizontalAlignment.Left,
        };
        var host = new Grid { MinWidth = 64, MinHeight = 64 };
        host.Children.Add(image);
        _ = LoadTileImageAsync(message, attachment, (bitmap, fromCache) =>
        {
            image.Source = bitmap;
        });
        return host;
    }

    /// <summary>
    /// Photo / video tile: a rounded rectangle filled with the preview bitmap
    /// (Rectangle + ImageBrush gives real rounded clipping), sized to the
    /// bitmap's aspect ratio within the Flutter client's 306 px height cap.
    /// </summary>
    private FrameworkElement CreateVisualTile(Message message, Attachment attachment)
    {
        var initialSize = attachment.Width > 0 && attachment.Height > 0
            ? MessageSemantics.ComputeChatImageSize(attachment.Width, attachment.Height)
            : (Width: 240.0, Height: 170.0, IsLongImage: false);
        var surface = new Rectangle
        {
            RadiusX = 14,
            RadiusY = 14,
            Width = initialSize.Width,
            Height = initialSize.Height,
            Fill = ThemeBrush("MicaGoChatChipBrush"),
        };
        var placeholderIcon = new FontIcon
        {
            Glyph = attachment.IsVideo ? "\uE714" : "\uEB9F",
            FontSize = 22,
            Foreground = ThemeBrush("TextFillColorSecondaryBrush"),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };

        var host = new Grid();
        host.Children.Add(surface);
        host.Children.Add(placeholderIcon);

        Border? longBadge = null;
        if (attachment.IsVideo)
        {
            var playBadge = new Border
            {
                Width = 44,
                Height = 44,
                CornerRadius = new CornerRadius(22),
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(0x99, 0x00, 0x00, 0x00)),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                IsHitTestVisible = false,
                Child = new FontIcon
                {
                    Glyph = "\uE768",
                    FontSize = 16,
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                },
            };
            host.Children.Add(playBadge);
        }
        else
        {
            longBadge = new Border
            {
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 2, 6, 2),
                Margin = new Thickness(8),
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(0xB3, 0x00, 0x00, 0x00)),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                IsHitTestVisible = false,
                Visibility = Visibility.Collapsed,
                Child = new TextBlock
                {
                    Text = AppServices.Current.Localization["longImage"],
                    FontSize = 11,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                },
            };
            host.Children.Add(longBadge);
        }

        _ = LoadTileImageAsync(message, attachment, (bitmap, fromCache) =>
        {
            placeholderIcon.Visibility = Visibility.Collapsed;
            var width = bitmap.PixelWidth > 0 ? bitmap.PixelWidth : 4;
            var height = bitmap.PixelHeight > 0 ? bitmap.PixelHeight : 3;
            var (tileWidth, tileHeight, isLongImage) = MessageSemantics.ComputeChatImageSize(
                width, height, MediaMaxWidth, MediaMaxHeight);
            surface.Width = tileWidth;
            surface.Height = tileHeight;
            surface.Fill = new ImageBrush { ImageSource = bitmap, Stretch = Stretch.UniformToFill };
            if (longBadge is not null)
            {
                longBadge.Visibility = isLongImage ? Visibility.Visible : Visibility.Collapsed;
            }
        });

        host.Tapped += async (_, _) => await OpenInViewerAsync(message, attachment);
        return host;
    }

    private FrameworkElement CreateCardTile(string glyph, string title, string? subtitle, Func<Task>? onTap)
    {
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 13,
            MaxWidth = 220,
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        if (!string.IsNullOrWhiteSpace(subtitle))
        {
            text.Children.Add(new TextBlock
            {
                Text = subtitle,
                FontSize = 11,
                Foreground = ThemeBrush("TextFillColorSecondaryBrush"),
            });
        }

        var layout = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        layout.Children.Add(new Border
        {
            Width = 36,
            Height = 36,
            CornerRadius = new CornerRadius(18),
            Background = ThemeBrush("AccentFillColorDefaultBrush"),
            Child = new FontIcon
            {
                Glyph = glyph,
                FontSize = 14,
                Foreground = ThemeBrush("TextOnAccentFillColorPrimaryBrush"),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            },
        });
        layout.Children.Add(text);

        var card = new Border
        {
            MinWidth = 220,
            MaxWidth = 320,
            Padding = new Thickness(12, 10, 14, 10),
            Background = ThemeBrush("MicaGoChatCardBrush"),
            BorderBrush = ThemeBrush("MicaGoSubtleStrokeBrush"),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(14),
            Child = layout,
        };
        if (onTap is not null)
        {
            card.Tapped += async (_, _) => { try { await onTap(); } catch { } };
        }
        return card;
    }

    private async Task LoadTileImageAsync(Message message, Attachment attachment, Action<BitmapImage, bool> apply)
    {
        if (!AppServices.Current.Media.AccessAllowed) return;
        if (ThumbnailCache.TryGet(attachment.Id, out var cached))
        {
            // Memory hits render directly with no fade (Flutter C51 rule).
            apply(cached, true);
            return;
        }

        try
        {
            var api = AppServices.Current.Connection.Api;
            var path = AppServices.Current.Media.TryGetThumbnailPath(attachment.Id, includeGrid: false);
            if (path is null)
            {
                if (api is null)
                {
                    return;
                }
                path = await AppServices.Current.Media.GetThumbnailAsync(api, attachment.Id, includeGrid: false);
            }
            MediaGalleryCache.EnsureGridThumbnailInBackground(attachment.Id, path);
            if (_message?.PresentationKey != message.PresentationKey)
            {
                return;
            }
            var file = await StorageFile.GetFileFromPathAsync(path);
            using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
            var bitmap = new BitmapImage { DecodePixelWidth = 720 };
            await bitmap.SetSourceAsync(stream);
            if (!AppServices.Current.Media.AccessAllowed) return;
            ThumbnailCache.Set(attachment.Id, bitmap);
            if (_message?.PresentationKey == message.PresentationKey)
            {
                apply(bitmap, false);
            }
        }
        catch { }
    }

    private async Task OpenInViewerAsync(Message message, Attachment attachment)
    {
        if (MediaViewerRequested is { } handler)
        {
            handler.Invoke(this, (message, attachment));
            return;
        }
        try
        {
            await MediaViewerService.ShowAsync(XamlRoot, message, attachment);
        }
        catch { }
    }

    private async Task OpenFileAsync(Attachment attachment)
    {
        var api = AppServices.Current.Connection.Api;
        if (api is null)
        {
            return;
        }
        var path = await AppServices.Current.Media.GetLaunchablePathAsync(api, attachment.Id, attachment.FileName);
        await Windows.System.Launcher.LaunchFileAsync(await StorageFile.GetFileFromPathAsync(path));
    }

    private static async Task LaunchUriAsync(string url)
    {
        if (Uri.TryCreate(url, UriKind.Absolute, out var uri))
        {
            await Windows.System.Launcher.LaunchUriAsync(uri);
        }
    }

    // ----- overlays and captions -----

    private void ApplyReactions(Message message, bool outgoing)
    {
        var reactions = message.Reactions ?? [];
        var visible = reactions.Count > 0;
        ReactionChip.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        if (visible)
        {
            FlagEmojiTextRenderer.SetText(ReactionText, string.Join(" ", reactions), 13,
                AppServices.Current.Appearance.TwemojiFlagsEnabled);
        }
        else if (ReactionText.Blocks.Count > 0)
        {
            ReactionText.Blocks.Clear();
        }
        // The chip overlays the bubble's top corner on the side opposite the
        // sender, exactly like the Flutter client's _ReactionChips placement.
        ReactionChip.HorizontalAlignment = outgoing ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        // Flutter C81: reserve room above the bubble so the chip overlaps only its
        // own bubble (~6px) instead of poking into the row above.
        BubbleBlocks.Margin = visible ? new Thickness(0, 20, 0, 0) : new Thickness(0);
    }

    private void ApplyEffectAndFooter(Message message, bool outgoing)
    {
        var effect = message.EffectLabel;
        EffectRow.Visibility = string.IsNullOrWhiteSpace(effect) ? Visibility.Collapsed : Visibility.Visible;
        EffectText.Text = effect ?? string.Empty;

        var footerLabel = message.ShowFooter ? FooterLabel(message) : string.Empty;
        FooterText.Visibility = message.ShowFooter ? Visibility.Visible : Visibility.Collapsed;
        FooterText.Text = footerLabel;
    }

    // ----- send effects -----

    private static bool IsInvisibleInk(string? id) =>
        id?.Contains("invisibleink", StringComparison.OrdinalIgnoreCase) == true;

    private static bool IsBubbleEffect(string? id) =>
        id?.Contains("expressivesend", StringComparison.OrdinalIgnoreCase) == true;

    private void ApplyInvisibleInk(Message message)
    {
        var covered = IsInvisibleInk(message.ExpressiveSendStyleId)
            && !RevealedInkKeys.Contains(message.PresentationKey);
        InkCover.Visibility = covered ? Visibility.Visible : Visibility.Collapsed;
    }

    private void InkCover_Tapped(object sender, TappedRoutedEventArgs e)
    {
        if (_message is null)
        {
            return;
        }
        e.Handled = true;
        RevealedInkKeys.Add(_message.PresentationKey);
        InkCover.Visibility = Visibility.Collapsed;
    }

    private void EffectRow_Tapped(object sender, TappedRoutedEventArgs e)
    {
        var id = _message?.ExpressiveSendStyleId;
        if (string.IsNullOrWhiteSpace(id))
        {
            return;
        }
        e.Handled = true;
        if (IsInvisibleInk(id))
        {
            // Tapping the label re-covers the message, like the Flutter client.
            if (_message is { } message)
            {
                RevealedInkKeys.Remove(message.PresentationKey);
                InkCover.Visibility = Visibility.Visible;
            }
            return;
        }
        if (IsBubbleEffect(id))
        {
            PlayBubbleEffect(id);
            return;
        }
        ScreenEffectRequested?.Invoke(this, id);
    }

    private void PlayBubbleEffect(string id)
    {
        BubbleTransform.ScaleX = 1;
        BubbleTransform.ScaleY = 1;
        BubbleTransform.Rotation = 0;
        var storyboard = new Storyboard();
        if (id.Contains("impact", StringComparison.OrdinalIgnoreCase))
        {
            // Slam: drop in oversized and tilted, spring back into place.
            var spring = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.7 };
            storyboard.Children.Add(Animate(BubbleTransform, "ScaleX", 1.35, 1, 420, ease: spring));
            storyboard.Children.Add(Animate(BubbleTransform, "ScaleY", 1.35, 1, 420, ease: spring));
            storyboard.Children.Add(Animate(BubbleTransform, "Rotation", -4, 0, 420, ease: spring));
        }
        else if (id.Contains("loud", StringComparison.OrdinalIgnoreCase))
        {
            storyboard.Children.Add(Keyframes(BubbleTransform, "ScaleX", (0, 1), (120, 1.3), (260, 0.94), (360, 1.04), (440, 1)));
            storyboard.Children.Add(Keyframes(BubbleTransform, "ScaleY", (0, 1), (120, 1.3), (260, 0.94), (360, 1.04), (440, 1)));
            storyboard.Children.Add(Keyframes(BubbleTransform, "Rotation", (0, 0), (150, 2), (280, -2), (440, 0)));
        }
        else
        {
            // Gentle: rise from tiny.
            storyboard.Children.Add(Animate(BubbleTransform, "ScaleX", 0.6, 1, 480));
            storyboard.Children.Add(Animate(BubbleTransform, "ScaleY", 0.6, 1, 480));
        }
        storyboard.Begin();
    }

    // ----- reply jump / link preview -----

    private void ReplyPanel_Tapped(object sender, TappedRoutedEventArgs e)
    {
        var target = ThreadPresentation.NormalizeTarget(_message?.ReplyToGuid);
        if (string.IsNullOrWhiteSpace(target))
        {
            return;
        }
        e.Handled = true;
        ReplyJumpRequested?.Invoke(this, target!);
    }

    private void ApplyLinkPreview(Message message, string body)
    {
        LinkPreviewHost.Content = null;
        LinkPreviewHost.Visibility = Visibility.Collapsed;
        if (body.Length == 0 || message.Media.Any(item => item.IsLinkPreview))
        {
            return;
        }
        var urls = LinkPreviewSemantics.UrlsInText(body);
        if (urls.Count != 1)
        {
            return;
        }
        var card = new LinkPreviewCard(urls[0])
        {
            HorizontalAlignment = message.IsOutgoing ? HorizontalAlignment.Right : HorizontalAlignment.Left,
        };
        LinkPreviewHost.Content = card;
        LinkPreviewHost.Visibility = Visibility.Visible;
    }

    private static Timeline Animate(
        DependencyObject target, string property, double from, double to, int milliseconds,
        EasingFunctionBase? ease = null)
    {
        var animation = new DoubleAnimation
        {
            From = from,
            To = to,
            Duration = new Duration(TimeSpan.FromMilliseconds(milliseconds)),
            EasingFunction = ease ?? new CubicEase { EasingMode = EasingMode.EaseOut },
        };
        Storyboard.SetTarget(animation, target);
        Storyboard.SetTargetProperty(animation, property);
        return animation;
    }

    private static Timeline Keyframes(
        DependencyObject target, string property, params (int Ms, double Value)[] frames)
    {
        var animation = new DoubleAnimationUsingKeyFrames();
        foreach (var (ms, value) in frames)
        {
            animation.KeyFrames.Add(new EasingDoubleKeyFrame
            {
                KeyTime = KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(ms)),
                Value = value,
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
            });
        }
        Storyboard.SetTarget(animation, target);
        Storyboard.SetTargetProperty(animation, property);
        return animation;
    }

    private async Task OpenLocationAsync(Attachment attachment)
    {
        var api = AppServices.Current.Connection.Api;
        if (api is null)
        {
            return;
        }
        var path = AppServices.Current.Media.TryGetPath(attachment.Id)
            ?? await AppServices.Current.Media.GetAsync(api, attachment.Id);
        var text = await File.ReadAllTextAsync(path);
        var url = LinkPreviewSemantics.UrlsInText(text).FirstOrDefault();
        if (url is not null)
        {
            await LaunchUriAsync(url);
        }
    }

    private static string InteractiveAppTitle(string bundleId)
    {
        if (bundleId.Contains("Handwriting", StringComparison.OrdinalIgnoreCase))
        {
            return HandwritingLabel();
        }
        if (bundleId.Contains("DigitalTouch", StringComparison.OrdinalIgnoreCase))
        {
            return "Digital Touch";
        }
        var tail = bundleId.Split('.', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? bundleId;
        tail = tail.Replace("MessagesExtension", string.Empty).Replace("MobileSMS", "iMessage");
        return string.IsNullOrWhiteSpace(tail) ? "App" : tail;
    }

    private void ApplyPendingOverlays(Message message)
    {
        var uploading = message.IsPending
            && message.DeliveryState == MessageDeliveryState.Sending
            && message.Media.Count > 0;
        var failed = message.IsPending
            && message.DeliveryState == MessageDeliveryState.Failed
            && message.Media.Count > 0;

        UploadDim.Visibility = uploading ? Visibility.Visible : Visibility.Collapsed;
        UploadRing.Visibility = uploading ? Visibility.Visible : Visibility.Collapsed;
        UploadRing.Value = message.UploadProgress;

        FailedBadge.Visibility = failed ? Visibility.Visible : Visibility.Collapsed;
        FailedText.Text = NotDeliveredLabel();
        ToolTipService.SetToolTip(FailedBadge,message.ErrorText);
        BubbleBlocks.Opacity = failed ? 0.55 : 1;
    }

    private void ApplyTimestampToolTip(Message message)
    {
        if (message.DateCreated <= 0)
        {
            ToolTipService.SetToolTip(BubbleStack, null);
            return;
        }
        var stamp = DateTimeOffset.FromUnixTimeMilliseconds(message.DateCreated).LocalDateTime;
        ToolTipService.SetToolTip(BubbleStack, stamp.ToString("f", CultureInfo.CurrentCulture));
    }

    private static string VoiceMessageLabel() => AppServices.Current.Localization.Language switch
    {
        "zh-Hans" => "语音消息",
        "zh-Hant" => "語音訊息",
        _ => "Voice message",
    };

    private static string SharedLocationLabel() => AppServices.Current.Localization.Language switch
    {
        "zh-Hans" => "共享位置",
        "zh-Hant" => "共享位置",
        _ => "Shared location",
    };

    private static string InteractiveMessageLabel() => AppServices.Current.Localization.Language switch
    {
        "zh-Hans" => "互动消息",
        "zh-Hant" => "互動訊息",
        _ => "Interactive message",
    };

    private static string HandwritingLabel() => AppServices.Current.Localization.Language switch
    {
        "zh-Hans" => "手写",
        "zh-Hant" => "手寫",
        _ => "Handwriting",
    };

    private static string NotDeliveredLabel() => AppServices.Current.Localization.Language switch
    {
        "zh-Hans" => "未送达 · 右键重试",
        "zh-Hant" => "未送達 · 右鍵重試",
        _ => "Not delivered · right-click to retry",
    };

    private Brush ThemeBrush(string key)
    {
        var themeKey = ActualTheme == ElementTheme.Light ? "Light" : "Default";
        if (TryFindThemeBrush(Application.Current.Resources, themeKey, key) is { } themed)
            return themed;
        if (Application.Current.Resources.TryGetValue(key, out var value) && value is Brush brush)
            return brush;
        return new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }

    private static Brush? TryFindThemeBrush(ResourceDictionary resources, string themeKey, string key)
    {
        if (resources.ThemeDictionaries.TryGetValue(themeKey, out var dictObj) &&
            dictObj is ResourceDictionary themeDict &&
            themeDict.TryGetValue(key, out var themedValue) &&
            themedValue is Brush themedBrush)
        {
            return themedBrush;
        }
        if (themeKey == "Default" &&
            resources.ThemeDictionaries.TryGetValue("Dark", out var darkObj) &&
            darkObj is ResourceDictionary darkDict &&
            darkDict.TryGetValue(key, out var darkValue) &&
            darkValue is Brush darkBrush)
        {
            return darkBrush;
        }
        foreach (var merged in resources.MergedDictionaries)
        {
            if (TryFindThemeBrush(merged, themeKey, key) is { } found)
                return found;
        }
        return null;
    }

    private static string FooterLabel(Message message)
    {
        var language = AppServices.Current.Localization.Language;
        var labels = language switch
        {
            "zh-Hans" => new[] { "发送中", "已发送", "已送达", "已读", "发送失败" },
            "zh-Hant" => new[] { "傳送中", "已傳送", "已送達", "已讀", "傳送失敗" },
            _ => new[] { "Sending", "Sent", "Delivered", "Read", "Failed to send" },
        };
        var state = message.DeliveryState switch
        {
            MessageDeliveryState.Sending => labels[0],
            MessageDeliveryState.Sent => labels[1],
            MessageDeliveryState.Delivered => labels[2],
            MessageDeliveryState.Read => $"{labels[3]} · {message.SentAt}",
            MessageDeliveryState.Failed => labels[4]+" · "+AppServices.Current.Localization["retry"],
            MessageDeliveryState.AwaitingConfirmation => language switch {"zh-Hans"=>"等待发送确认","zh-Hant"=>"等待傳送確認",_=>"Waiting for confirmation"},
            _ => message.SentAt,
        };
        if (message.IsEdited)
        {
            state += " · " + (language == "zh-Hans" ? "已编辑" : language == "zh-Hant" ? "已編輯" : "Edited");
        }
        return state;
    }
}

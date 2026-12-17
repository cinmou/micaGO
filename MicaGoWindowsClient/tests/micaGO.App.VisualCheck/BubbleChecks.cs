using MicaGo.Core.Models;

namespace MicaGo.App.Controls;

public sealed partial class MessageBubble
{
    internal Task CheckViewerAsync(Message message, Attachment item) => OpenInViewerAsync(message, item);
}

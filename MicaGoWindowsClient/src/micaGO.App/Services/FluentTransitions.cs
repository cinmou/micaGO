using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Windows.UI.ViewManagement;

namespace MicaGo.App.Services;

internal static class FluentTransitions
{
    private static readonly UISettings UiSettings = new();

    public static bool AnimationsEnabled
    {
        get
        {
            try { return UiSettings.AnimationsEnabled; }
            catch { return false; }
        }
    }

    public static void ResetVisual(UIElement element)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Translation");
        visual.StopAnimation("Opacity");
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1f;
    }

    public static void PlayEntrance(UIElement element, float fromX, float fromY, int translationMs = 200, int opacityMs = 160)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Translation");
        visual.StopAnimation("Opacity");
        if (!AnimationsEnabled)
        {
            visual.Properties.InsertVector3("Translation", Vector3.Zero);
            visual.Opacity = 1f;
            return;
        }

        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(0.1f, 0.9f), new Vector2(0.2f, 1.0f));

        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0f, 0f);
        opacity.InsertKeyFrame(1f, 1f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(opacityMs);

        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1f;
        visual.StartAnimation("Opacity", opacity);

        if (fromX != 0f || fromY != 0f)
        {
            var translation = compositor.CreateVector3KeyFrameAnimation();
            translation.InsertKeyFrame(0f, new Vector3(fromX, fromY, 0f));
            translation.InsertKeyFrame(1f, Vector3.Zero, easing);
            translation.Duration = TimeSpan.FromMilliseconds(translationMs);
            visual.StartAnimation("Translation", translation);
        }
    }
}

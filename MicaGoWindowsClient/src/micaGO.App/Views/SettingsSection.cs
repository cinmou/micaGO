namespace MicaGo.App.Views;

public enum SettingsSection
{
    General,
    Appearance,
    Notifications,
    Data,
    Developer,
    About,
}

internal static class SettingsSectionParser
{
    public static SettingsSection Parse(string? tag) => tag?.ToLowerInvariant() switch
    {
        "appearance" => SettingsSection.Appearance,
        "notifications" => SettingsSection.Notifications,
        "data" => SettingsSection.Data,
        "developer" => SettingsSection.Developer,
        "about" => SettingsSection.About,
        _ => SettingsSection.General,
    };
}

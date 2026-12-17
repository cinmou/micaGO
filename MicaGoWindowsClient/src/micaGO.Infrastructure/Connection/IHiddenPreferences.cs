namespace MicaGo.Infrastructure.Connection;

public interface IHiddenPreferences
{
    int LegacyCount { get; }
    bool HasConflicts { get; }
    bool Pending { get; }
    string? ErrorKey { get; }
    event EventHandler? Changed;
    Task SyncAsync(CancellationToken ct = default);
    Task ImportLegacyAsync(CancellationToken ct = default);
    Task ResolveConflictsAsync(bool useMine, CancellationToken ct = default);
}

namespace MicaGo.Core.Models;

public sealed record ContactMatch(
    string Identity,
    string DisplayName,
    string? AvatarPath,
    string Source,
    long UpdatedAt,
    string ContactId,
    string? AvatarHash = null);

public sealed record ServerContactRecord(
    string Id,
    string Name,
    IReadOnlyList<string> Addresses,
    string? AvatarHash = null);

public sealed record ServerContactsSnapshot(
    bool SyncEnabled,
    long Revision,
    bool Unchanged,
    IReadOnlyList<ServerContactRecord> Contacts);

using System.Globalization;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using MicaGo.Core.Models;

namespace MicaGo.Infrastructure.Storage;

public sealed class LocalCacheStore : IDisposable
{
    private const string HiddenFilterSql = "(guid NOT IN (SELECT guid FROM hidden_messages) AND (chat_guid || char(31) || guid) NOT IN (SELECT guid FROM hidden_messages))";
    private const string DetailCandidateSql = "(instr(json, '\"Attachments\":[{') > 0 OR instr(json, 'http://') > 0 OR instr(json, 'https://') > 0)";

    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly string _connectionString;
    private bool _initialized;

    public LocalCacheStore(string? databasePath = null)
    {
        var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO");
        Directory.CreateDirectory(root);
        DatabasePath = databasePath ?? Path.Combine(root, "cache.db");
        _connectionString = new SqliteConnectionStringBuilder { DataSource = DatabasePath, Mode = SqliteOpenMode.ReadWriteCreate }.ToString();
    }

    public string DatabasePath { get; }

    public async Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken);
        try
        {
            if (_initialized) return;
            await using var db = new SqliteConnection(_connectionString);
            await db.OpenAsync(cancellationToken);
            await ExecuteAsync(db, """
                PRAGMA journal_mode=WAL;
                PRAGMA foreign_keys=ON;
                CREATE TABLE IF NOT EXISTS chats (
                    guid TEXT PRIMARY KEY,
                    updated_at INTEGER NOT NULL,
                    json TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS messages (
                    guid TEXT NOT NULL,
                    chat_guid TEXT NOT NULL,
                    date_created INTEGER NOT NULL,
                    json TEXT NOT NULL,
                    PRIMARY KEY(chat_guid, guid)
                );
                CREATE INDEX IF NOT EXISTS idx_messages_chat_date ON messages(chat_guid, date_created DESC);
                CREATE INDEX IF NOT EXISTS idx_messages_details ON messages(chat_guid, date_created DESC)
                    WHERE instr(json, '"Attachments":[{') > 0 OR instr(json, 'http://') > 0 OR instr(json, 'https://') > 0;
                CREATE TABLE IF NOT EXISTS settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS contacts (
                    identity TEXT PRIMARY KEY,
                    contact_id TEXT NOT NULL DEFAULT '',
                    display_name TEXT NOT NULL,
                    avatar_path TEXT,
                    source TEXT NOT NULL,
                    updated_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS server_contacts (
                    identity TEXT PRIMARY KEY,
                    contact_id TEXT NOT NULL,
                    display_name TEXT NOT NULL,
                    avatar_hash TEXT,
                    avatar_path TEXT,
                    updated_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS hidden_messages (
                    guid TEXT PRIMARY KEY,
                    hidden_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS hidden_chats (
                    guid TEXT PRIMARY KEY,
                    hidden_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS pending_sends (
                    temp_id TEXT PRIMARY KEY,
                    chat_guid TEXT NOT NULL,
                    date_created INTEGER NOT NULL,
                    json TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS send_confirmations (
                    chat_guid TEXT NOT NULL, temp_id TEXT NOT NULL, server_guid TEXT NOT NULL,
                    PRIMARY KEY(chat_guid,temp_id), UNIQUE(chat_guid,server_guid)
                );
                """, cancellationToken);
            await MigrateMessageIdentityAsync(db, cancellationToken);
            if (await HasColumnAsync(db, "pending_uploads", "temp_id", cancellationToken))
                await ExecuteAsync(db, "BEGIN; INSERT OR IGNORE INTO pending_sends SELECT * FROM pending_uploads; DROP TABLE pending_uploads; COMMIT;", cancellationToken);
            if (!await HasColumnAsync(db, "contacts", "contact_id", cancellationToken))
                await ExecuteAsync(db, "ALTER TABLE contacts ADD COLUMN contact_id TEXT NOT NULL DEFAULT '';", cancellationToken);
            await ExecuteAsync(db, "UPDATE contacts SET contact_id='legacy:' || lower(hex(randomblob(16))) WHERE contact_id='';", cancellationToken);
            _initialized = true;
        }
        finally { _gate.Release(); }
    }

    private async Task WithDbAsync(Func<SqliteConnection, CancellationToken, Task> action, CancellationToken ct)
    {
        await EnsureInitializedAsync(ct);
        await _gate.WaitAsync(ct);
        try
        {
            await using var db = new SqliteConnection(_connectionString);
            await db.OpenAsync(ct);
            await action(db, ct);
        }
        finally { _gate.Release(); }
    }

    private async Task<T> WithDbAsync<T>(Func<SqliteConnection, CancellationToken, Task<T>> action, CancellationToken ct)
    {
        await EnsureInitializedAsync(ct);
        await _gate.WaitAsync(ct);
        try
        {
            await using var db = new SqliteConnection(_connectionString);
            await db.OpenAsync(ct);
            return await action(db, ct);
        }
        finally { _gate.Release(); }
    }

    public Task UpsertChatsAsync(IEnumerable<ChatSummary> chats, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var transaction = db.BeginTransaction();
            foreach (var chat in chats)
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = transaction;
                cmd.CommandText = "INSERT INTO chats(guid, updated_at, json) VALUES($id,$at,$json) ON CONFLICT(guid) DO UPDATE SET updated_at=excluded.updated_at,json=excluded.json";
                cmd.Parameters.AddWithValue("$id", chat.Id);
                cmd.Parameters.AddWithValue("$at", chat.UpdatedAt);
                cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(chat));
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await transaction.CommitAsync(ct);
        }, cancellationToken);

    public Task RemoveChatsAsync(IEnumerable<string> chatIds, CancellationToken cancellationToken = default)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0) return Task.CompletedTask;
        return WithDbAsync(async (db, ct) =>
        {
            await using var transaction = db.BeginTransaction();
            foreach (var id in distinct)
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = transaction;
                cmd.CommandText = """
                    DELETE FROM chats WHERE guid=$id;
                    DELETE FROM messages WHERE chat_guid=$id;
                    DELETE FROM pending_sends WHERE chat_guid=$id;
                    DELETE FROM send_confirmations WHERE chat_guid=$id;
                    """;
                cmd.Parameters.AddWithValue("$id", id);
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await transaction.CommitAsync(ct);
        }, cancellationToken);
    }

    public Task UpsertMessagesAsync(IEnumerable<Message> messages, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var transaction = db.BeginTransaction();
            bool? hasPendingSends = null;
            foreach (var message in messages.Where(item => !item.IsPending))
            {
                if (message.IsOutgoing)
                {
                    if (hasPendingSends is null)
                    {
                        await using var check = db.CreateCommand();
                        check.Transaction = transaction;
                        check.CommandText = "SELECT 1 FROM pending_sends LIMIT 1";
                        hasPendingSends = await check.ExecuteScalarAsync(ct) is not null;
                    }
                    if (hasPendingSends.Value)
                        await ReconcilePendingSendAsync(db, transaction, message, ct);
                }
                await using var cmd = db.CreateCommand();
                cmd.Transaction = transaction;
                cmd.CommandText = "INSERT INTO messages(guid,chat_guid,date_created,json) VALUES($id,$chat,$at,$json) ON CONFLICT(chat_guid,guid) DO UPDATE SET date_created=excluded.date_created,json=excluded.json";
                cmd.Parameters.AddWithValue("$id", message.Id);
                cmd.Parameters.AddWithValue("$chat", message.ChatId);
                cmd.Parameters.AddWithValue("$at", message.DateCreated);
                cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(message with { PresentationId = null }));
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await transaction.CommitAsync(ct);
        }, cancellationToken);

    private static async Task ReconcilePendingSendAsync(SqliteConnection db, SqliteTransaction tx, Message server, CancellationToken ct)
    {
        if (!server.IsOutgoing) return;
        await using var claimed = db.CreateCommand();
        claimed.Transaction = tx;
        claimed.CommandText = "SELECT temp_id FROM send_confirmations WHERE chat_guid=$chat AND server_guid=$guid";
        claimed.Parameters.AddWithValue("$chat", server.ChatId);
        claimed.Parameters.AddWithValue("$guid", server.Id);
        if (await claimed.ExecuteScalarAsync(ct) is not null) return;
        var pending = new List<Message>();
        await using (var query = db.CreateCommand())
        {
            query.Transaction = tx;
            query.CommandText = "SELECT json FROM pending_sends WHERE chat_guid=$chat";
            query.Parameters.AddWithValue("$chat", server.ChatId);
            await using var reader = await query.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
                pending.Add(JsonSerializer.Deserialize<PendingSend>(reader.GetString(0))!.ToMessage());
        }
        var match = server.PresentationId is { } exact
            ? pending.FirstOrDefault(row => row.PresentationKey == exact)
            : MessageSemantics.MatchingPending(pending, server);
        if (match is null) return;
        await using var command = db.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "INSERT INTO send_confirmations(chat_guid,temp_id,server_guid) VALUES($chat,$temp,$server); DELETE FROM pending_sends WHERE temp_id=$temp AND chat_guid=$chat;";
        command.Parameters.AddWithValue("$chat", server.ChatId);
        command.Parameters.AddWithValue("$temp", match.Id);
        command.Parameters.AddWithValue("$server", server.Id);
        await command.ExecuteNonQueryAsync(ct);
    }

    public Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken cancellationToken = default) =>
        ReadJsonRowsAsync<ChatSummary>("SELECT json FROM chats ORDER BY updated_at DESC", cancellationToken);

    public Task<IReadOnlyList<Message>> GetMessagesAsync(string chatId, int limit = 100, int offset = 0, CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlyList<Message>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT json FROM messages WHERE chat_guid=$chat ORDER BY date_created DESC LIMIT $limit OFFSET $offset";
            cmd.Parameters.AddWithValue("$chat", chatId);
            cmd.Parameters.AddWithValue("$limit", limit);
            cmd.Parameters.AddWithValue("$offset", offset);
            var rows = new List<Message>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            rows.Reverse();
            return rows;
        }, cancellationToken);

    /// <summary>
    /// Paginates older locally cached messages across <paramref name="chatIds"/>.
    /// Uses <c>&lt;=</c> with <paramref name="excludeGuids"/> so bursts sharing the
    /// exact boundary millisecond are never skipped, and excludes hidden rows in SQL.
    /// </summary>
    public Task<IReadOnlyList<Message>> GetMessagesBeforeAsync(
        IReadOnlyList<string> chatIds,
        long beforeDateCreated,
        int limit = 50,
        CancellationToken cancellationToken = default,
        IReadOnlyCollection<string>? excludeGuids = null)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0 || limit <= 0) return Task.FromResult<IReadOnlyList<Message>>([]);
        var excluded = excludeGuids?.Where(g => !string.IsNullOrWhiteSpace(g)).Distinct(StringComparer.Ordinal).ToArray() ?? [];
        return WithDbAsync<IReadOnlyList<Message>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            var placeholders = new string[distinct.Length];
            for (var i = 0; i < distinct.Length; i++)
            {
                placeholders[i] = $"$c{i}";
                cmd.Parameters.AddWithValue(placeholders[i], distinct[i]);
            }
            var dateClause = excluded.Length == 0 ? "date_created < $before" : "date_created <= $before";
            var excludeClause = string.Empty;
            if (excluded.Length > 0)
            {
                var exPlaceholders = new string[excluded.Length];
                for (var i = 0; i < excluded.Length; i++)
                {
                    exPlaceholders[i] = $"$e{i}";
                    cmd.Parameters.AddWithValue(exPlaceholders[i], excluded[i]);
                }
                excludeClause = $" AND guid NOT IN ({string.Join(',', exPlaceholders)})";
            }
            cmd.CommandText = $"SELECT json FROM messages WHERE chat_guid IN ({string.Join(',', placeholders)}) AND {dateClause}{excludeClause} AND {HiddenFilterSql} ORDER BY date_created DESC, rowid DESC LIMIT $limit";
            cmd.Parameters.AddWithValue("$before", beforeDateCreated);
            cmd.Parameters.AddWithValue("$limit", limit);
            var rows = new List<Message>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            rows.Reverse();
            return rows;
        }, cancellationToken);
    }

    public Task<IReadOnlyList<Message>> GetThreadDetailCandidatesAsync(
        IReadOnlyList<string> chatIds,
        int limit = 250,
        CancellationToken cancellationToken = default,
        int offset = 0)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0 || limit <= 0) return Task.FromResult<IReadOnlyList<Message>>([]);
        return WithDbAsync<IReadOnlyList<Message>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            var placeholders = new string[distinct.Length];
            for (var i = 0; i < distinct.Length; i++)
            {
                placeholders[i] = $"$c{i}";
                cmd.Parameters.AddWithValue(placeholders[i], distinct[i]);
            }
            cmd.CommandText = $"SELECT json FROM messages WHERE chat_guid IN ({string.Join(',', placeholders)}) AND {DetailCandidateSql} AND {HiddenFilterSql} ORDER BY date_created DESC, rowid DESC LIMIT $limit OFFSET $offset";
            cmd.Parameters.AddWithValue("$offset", offset);
            cmd.Parameters.AddWithValue("$limit", limit);
            var rows = new List<Message>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            return rows;
        }, cancellationToken);
    }

    public Task<IReadOnlyList<Message>> SearchMessagesLocalAsync(
        string query,
        IReadOnlyList<string>? chatIds = null,
        int limit = 50,
        CancellationToken cancellationToken = default)
    {
        var trimmed = query.Trim();
        if (trimmed.Length == 0 || limit <= 0) return Task.FromResult<IReadOnlyList<Message>>([]);
        var distinct = chatIds?.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        return WithDbAsync<IReadOnlyList<Message>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            var where = new List<string> { HiddenFilterSql, "instr(lower(json), lower($q)) > 0" };
            cmd.Parameters.AddWithValue("$q", trimmed);
            if (distinct is { Length: > 0 })
            {
                var placeholders = new string[distinct.Length];
                for (var i = 0; i < distinct.Length; i++)
                {
                    placeholders[i] = $"$c{i}";
                    cmd.Parameters.AddWithValue(placeholders[i], distinct[i]);
                }
                where.Add($"chat_guid IN ({string.Join(',', placeholders)})");
            }
            cmd.CommandText = $"SELECT json FROM messages WHERE {string.Join(" AND ", where)} ORDER BY date_created DESC, rowid DESC LIMIT $scanLimit";
            cmd.Parameters.AddWithValue("$scanLimit", Math.Min(500, limit * 4));
            var matches = new List<Message>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct) && matches.Count < limit)
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is null || item.IsRetracted || item.IsReaction) continue;
                var visible = MessageSemantics.VisibleText(item.Text);
                var matchedText = visible.Contains(trimmed, StringComparison.OrdinalIgnoreCase);
                var matchedAttachment = item.Media.Any(a => a.FileName.Contains(trimmed, StringComparison.OrdinalIgnoreCase));
                if (matchedText || matchedAttachment) matches.Add(item);
            }
            return matches;
        }, cancellationToken);
    }

    public Task<string?> GetSettingAsync(string key, CancellationToken cancellationToken = default) =>
        WithDbAsync<string?>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT value FROM settings WHERE key=$key";
            cmd.Parameters.AddWithValue("$key", key);
            return await cmd.ExecuteScalarAsync(ct) as string;
        }, cancellationToken);

    public Task SetSettingAsync(string key, string value, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "INSERT INTO settings(key,value) VALUES($key,$value) ON CONFLICT(key) DO UPDATE SET value=excluded.value";
            cmd.Parameters.AddWithValue("$key", key);
            cmd.Parameters.AddWithValue("$value", value);
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

    public Task SetSettingsAsync(IEnumerable<KeyValuePair<string, string>> settings, CancellationToken cancellationToken = default)
    {
        var items = settings as ICollection<KeyValuePair<string, string>> ?? settings.ToArray();
        if (items.Count == 0) return Task.CompletedTask;
        return WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            foreach (var (key, value) in items)
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "INSERT INTO settings(key,value) VALUES($key,$value) ON CONFLICT(key) DO UPDATE SET value=excluded.value";
                cmd.Parameters.AddWithValue("$key", key);
                cmd.Parameters.AddWithValue("$value", value);
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);
    }

    public Task AdvanceReadWatermarkAsync(string route, long timestamp, CancellationToken cancellationToken = default)
    {
        if (timestamp <= 0) return Task.CompletedTask;
        return AdvanceReadWatermarksAsync([new KeyValuePair<string, long>(route, timestamp)], cancellationToken);
    }

    public Task AdvanceReadWatermarksAsync(IEnumerable<KeyValuePair<string, long>> watermarks, CancellationToken cancellationToken = default)
    {
        var items = watermarks.Where(pair => pair.Value > 0).ToArray();
        if (items.Length == 0) return Task.CompletedTask;
        return WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            foreach (var (route, timestamp) in items)
            {
                await using var command = db.CreateCommand();
                command.Transaction = tx;
                command.CommandText = "INSERT INTO settings(key,value) VALUES($key,$value) ON CONFLICT(key) DO UPDATE SET value=excluded.value WHERE CAST(settings.value AS INTEGER)<CAST(excluded.value AS INTEGER)";
                command.Parameters.AddWithValue("$key", SettingKeys.ReadWatermark(route));
                command.Parameters.AddWithValue("$value", timestamp.ToString(CultureInfo.InvariantCulture));
                await command.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);
    }

    public Task DeleteMessageAsync(string chatGuid, string guid, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "DELETE FROM messages WHERE chat_guid=$chat AND guid=$id";
            cmd.Parameters.AddWithValue("$chat", chatGuid);
            cmd.Parameters.AddWithValue("$id", guid);
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

    public Task UpsertPendingSendAsync(PendingSend upload, CancellationToken cancellationToken = default) =>
        WritePendingSendAsync(upload, true, cancellationToken);

    public Task UpdatePendingSendAsync(PendingSend upload, CancellationToken cancellationToken = default) =>
        WritePendingSendAsync(upload, false, cancellationToken);

    private Task WritePendingSendAsync(PendingSend upload, bool insert, CancellationToken ct) =>
        WithDbAsync(async (db, token) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = insert
                ? "INSERT INTO pending_sends(temp_id,chat_guid,date_created,json) SELECT $id,$chat,$at,$json WHERE NOT EXISTS(SELECT 1 FROM send_confirmations WHERE chat_guid=$chat AND temp_id=$id) ON CONFLICT(temp_id) DO UPDATE SET json=excluded.json,date_created=excluded.date_created"
                : "UPDATE pending_sends SET json=$json,date_created=$at WHERE temp_id=$id AND chat_guid=$chat";
            cmd.Parameters.AddWithValue("$id", upload.TempId);
            cmd.Parameters.AddWithValue("$chat", upload.ChatId);
            cmd.Parameters.AddWithValue("$at", upload.DateCreated);
            cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(upload));
            await cmd.ExecuteNonQueryAsync(token);
        }, ct);

    public Task<IReadOnlyList<PendingSend>> GetPendingSendsAsync(string? chatId = null, CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlyList<PendingSend>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT json FROM pending_sends WHERE ($chat IS NULL OR chat_guid=$chat) ORDER BY date_created";
            cmd.Parameters.AddWithValue("$chat", (object?)chatId ?? DBNull.Value);
            var rows = new List<PendingSend>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var row = JsonSerializer.Deserialize<PendingSend>(reader.GetString(0));
                if (row is not null) rows.Add(row);
            }
            return rows;
        }, cancellationToken);

    public Task<IReadOnlyDictionary<string, IReadOnlyList<PendingSend>>> GetAllPendingSendsByChatAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlyDictionary<string, IReadOnlyList<PendingSend>>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT json FROM pending_sends ORDER BY date_created";
            var map = new Dictionary<string, List<PendingSend>>(StringComparer.OrdinalIgnoreCase);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var row = JsonSerializer.Deserialize<PendingSend>(reader.GetString(0));
                if (row is null) continue;
                if (!map.TryGetValue(row.ChatId, out var list))
                {
                    list = [];
                    map[row.ChatId] = list;
                }
                list.Add(row);
            }
            return map.ToDictionary(pair => pair.Key, pair => (IReadOnlyList<PendingSend>)pair.Value, StringComparer.OrdinalIgnoreCase);
        }, cancellationToken);

    public Task DeletePendingSendAsync(string tempId, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "DELETE FROM pending_sends WHERE temp_id=$id";
            cmd.Parameters.AddWithValue("$id", tempId);
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

    public Task<bool> ReplaceFailedPendingSendAsync(PendingSend previous, PendingSend next, CancellationToken ct = default) =>
        WithDbAsync(async (db, token) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "UPDATE pending_sends SET temp_id=$next,date_created=$at,json=$json WHERE temp_id=$old AND chat_guid=$chat AND json_extract(json,'$.State')='failed'";
            cmd.Parameters.AddWithValue("$next", next.TempId);
            cmd.Parameters.AddWithValue("$at", next.DateCreated);
            cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(next));
            cmd.Parameters.AddWithValue("$old", previous.TempId);
            cmd.Parameters.AddWithValue("$chat", previous.ChatId);
            return await cmd.ExecuteNonQueryAsync(token) == 1;
        }, ct);

    public Task HideMessagesAsync(IEnumerable<string> guids, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            foreach (var guid in guids.Where(value => !string.IsNullOrWhiteSpace(value)))
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "INSERT INTO hidden_messages(guid,hidden_at) VALUES($id,$at) ON CONFLICT(guid) DO NOTHING";
                cmd.Parameters.AddWithValue("$id", guid);
                cmd.Parameters.AddWithValue("$at", now);
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);

    public Task ApplyMessageVisibilityAsync(IEnumerable<string> keys, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            await using (var clear = db.CreateCommand())
            {
                clear.Transaction = tx;
                clear.CommandText = "DELETE FROM hidden_messages";
                await clear.ExecuteNonQueryAsync(ct);
            }
            var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            foreach (var key in keys)
            {
                await using var command = db.CreateCommand();
                command.Transaction = tx;
                command.CommandText = "INSERT INTO hidden_messages(guid,hidden_at) VALUES($key,$at)";
                command.Parameters.AddWithValue("$key", key);
                command.Parameters.AddWithValue("$at", now);
                await command.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);

    public Task<IReadOnlySet<string>> GetHiddenMessageKeysAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlySet<string>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT guid FROM hidden_messages";
            var rows = new HashSet<string>(StringComparer.Ordinal);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct)) rows.Add(reader.GetString(0));
            return rows;
        }, cancellationToken);

    public Task<IReadOnlyList<Message>> GetHiddenMessagesAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlyList<Message>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT DISTINCT m.json,h.guid FROM hidden_messages h LEFT JOIN messages m ON h.guid=(m.chat_guid || char(31) || m.guid) OR (instr(h.guid,char(31))=0 AND h.guid=m.guid) ORDER BY h.hidden_at DESC";
            var rows = new List<Message>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                if (!reader.IsDBNull(0))
                {
                    var row = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                    if (row is not null) rows.Add(row);
                }
                else
                {
                    var parts = reader.GetString(1).Split('\u001f');
                    if (parts.Length == 2) rows.Add(new Message(parts[1], parts[0], string.Empty, string.Empty, false, MessageDeliveryState.Sent));
                }
            }
            return rows;
        }, cancellationToken);

    public Task<int> RestoreHiddenMessagesAsync(IEnumerable<string> guids, CancellationToken cancellationToken = default)
    {
        var ids = guids.Where(value => !string.IsNullOrWhiteSpace(value)).Distinct(StringComparer.Ordinal).ToArray();
        if (ids.Length == 0) return Task.FromResult(0);
        return WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            var restored = 0;
            foreach (var guid in ids)
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "DELETE FROM hidden_messages WHERE guid=$id";
                cmd.Parameters.AddWithValue("$id", guid);
                restored += await cmd.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
            return restored;
        }, cancellationToken);
    }

    public Task<IReadOnlySet<string>> GetHiddenChatGuidsAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlySet<string>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT guid FROM hidden_chats";
            var rows = new HashSet<string>(StringComparer.Ordinal);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct)) rows.Add(reader.GetString(0));
            return rows;
        }, cancellationToken);

    public Task<IReadOnlyDictionary<string, string>> GetAllSettingsAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync<IReadOnlyDictionary<string, string>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT key,value FROM settings";
            var rows = new Dictionary<string, string>(StringComparer.Ordinal);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct)) rows[reader.GetString(0)] = reader.GetString(1);
            return rows;
        }, cancellationToken);

    public Task UpsertContactsAsync(IEnumerable<ContactMatch> contacts, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            foreach (var contact in contacts)
            {
                await using var cmd = db.CreateCommand();
                cmd.Transaction = tx;
                cmd.CommandText = "INSERT INTO contacts(identity,contact_id,display_name,avatar_path,source,updated_at) VALUES($id,$contact,$name,$avatar,$source,$at) ON CONFLICT(identity) DO UPDATE SET contact_id=excluded.contact_id,display_name=excluded.display_name,avatar_path=excluded.avatar_path,source=excluded.source,updated_at=excluded.updated_at";
                cmd.Parameters.AddWithValue("$id", NormalizeIdentity(contact.Identity));
                cmd.Parameters.AddWithValue("$contact", contact.ContactId);
                cmd.Parameters.AddWithValue("$name", contact.DisplayName);
                cmd.Parameters.AddWithValue("$avatar", (object?)contact.AvatarPath ?? DBNull.Value);
                cmd.Parameters.AddWithValue("$source", contact.Source);
                cmd.Parameters.AddWithValue("$at", contact.UpdatedAt);
                await cmd.ExecuteNonQueryAsync(ct);
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);

    public Task<ContactMatch?> ResolveContactAsync(string identity, CancellationToken cancellationToken = default) =>
        WithDbAsync<ContactMatch?>(async (db, ct) =>
        {
            var normalized = NormalizeIdentity(identity);
            var local = await QueryContactRowAsync(db, "contacts", normalized, identity, hasAvatarHash: false, ct);
            var server = await QueryContactRowAsync(db, "server_contacts", normalized, identity, hasAvatarHash: true, ct);
            return MergeLocalAndServerContact(local, server);
        }, cancellationToken);

    public Task<IReadOnlyDictionary<string, ContactMatch>> ResolveContactsBulkAsync(IEnumerable<string> identities, CancellationToken cancellationToken = default)
    {
        var distinct = identities.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0) return Task.FromResult<IReadOnlyDictionary<string, ContactMatch>>(new Dictionary<string, ContactMatch>(StringComparer.OrdinalIgnoreCase));
        return WithDbAsync<IReadOnlyDictionary<string, ContactMatch>>(async (db, ct) =>
        {
            var (localExact, localSuffix) = await LoadContactIndexAsync(db, "contacts", hasAvatarHash: false, ct);
            var (serverExact, serverSuffix) = await LoadContactIndexAsync(db, "server_contacts", hasAvatarHash: true, ct);
            var resolved = new Dictionary<string, ContactMatch>(StringComparer.OrdinalIgnoreCase);
            foreach (var identity in distinct)
            {
                var normalized = NormalizeIdentity(identity);
                var local = LookupContact(localExact, localSuffix, normalized, identity);
                var server = LookupContact(serverExact, serverSuffix, normalized, identity);
                var merged = MergeLocalAndServerContact(local, server);
                if (merged is not null) resolved[identity] = merged;
            }
            return resolved;
        }, cancellationToken);
    }

    private static ContactMatch? MergeLocalAndServerContact(ContactMatch? local, ContactMatch? server)
    {
        if (local is null) return server;
        var avatarPath = !string.IsNullOrWhiteSpace(local.AvatarPath) && File.Exists(local.AvatarPath)
            ? local.AvatarPath
            : server?.AvatarPath;
        var avatarHash = string.IsNullOrWhiteSpace(avatarPath) ? server?.AvatarHash : null;
        return local with { AvatarPath = avatarPath, AvatarHash = avatarHash };
    }

    private static async Task<(Dictionary<string, ContactMatch> Exact, Dictionary<string, ContactMatch> Suffix)> LoadContactIndexAsync(
        SqliteConnection db,
        string table,
        bool hasAvatarHash,
        CancellationToken ct)
    {
        var exact = new Dictionary<string, ContactMatch>(StringComparer.Ordinal);
        var suffix = new Dictionary<string, ContactMatch>(StringComparer.Ordinal);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = hasAvatarHash
            ? $"SELECT identity, contact_id, display_name, avatar_path, 'server', updated_at, avatar_hash FROM {table}"
            : $"SELECT identity, contact_id, display_name, avatar_path, source, updated_at, NULL FROM {table}";
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        while (await reader.ReadAsync(ct))
        {
            var storedIdentity = reader.GetString(0);
            var match = new ContactMatch(
                storedIdentity,
                reader.GetString(2),
                reader.IsDBNull(3) ? null : reader.GetString(3),
                reader.GetString(4),
                reader.GetInt64(5),
                reader.GetString(1),
                reader.IsDBNull(6) ? null : reader.GetString(6));
            exact[storedIdentity] = match;
            if (!storedIdentity.Contains('@'))
            {
                var digits = ExtractDigits(storedIdentity);
                if (digits.Length >= 10)
                    suffix.TryAdd(digits[^10..], match);
            }
        }
        return (exact, suffix);
    }

    private static ContactMatch? LookupContact(
        Dictionary<string, ContactMatch> exact,
        Dictionary<string, ContactMatch> suffix,
        string normalized,
        string originalIdentity)
    {
        if (exact.TryGetValue(normalized, out var direct))
            return direct with { Identity = originalIdentity };
        if (!normalized.Contains('@'))
        {
            var digits = ExtractDigits(normalized);
            if (digits.Length >= 10 && suffix.TryGetValue(digits[^10..], out var fallback))
                return fallback with { Identity = originalIdentity };
        }
        return null;
    }

    private static string ExtractDigits(string value)
    {
        var count = 0;
        foreach (var ch in value) if (char.IsDigit(ch)) count++;
        if (count == 0) return string.Empty;
        return string.Create(count, value, static (span, src) =>
        {
            var pos = 0;
            foreach (var ch in src) if (char.IsDigit(ch)) span[pos++] = ch;
        });
    }

    private static async Task<ContactMatch?> QueryContactRowAsync(SqliteConnection db, string table, string normalized, string originalIdentity, bool hasAvatarHash, CancellationToken cancellationToken)
    {
        var sql = hasAvatarHash
            ? $"SELECT contact_id, display_name, avatar_path, 'server', updated_at, avatar_hash FROM {table} WHERE identity=$id"
            : $"SELECT contact_id, display_name, avatar_path, source, updated_at, NULL FROM {table} WHERE identity=$id";
        await using (var cmd = db.CreateCommand())
        {
            cmd.CommandText = sql;
            cmd.Parameters.AddWithValue("$id", normalized);
            await using var row = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await row.ReadAsync(cancellationToken))
                return ReadContactMatch(row, originalIdentity);
        }
        if (!normalized.Contains('@'))
        {
            var digits = ExtractDigits(normalized);
            if (digits.Length >= 10)
            {
                var suffix = digits[^10..];
                await using var fallback = db.CreateCommand();
                fallback.CommandText = hasAvatarHash
                    ? $"SELECT contact_id, display_name, avatar_path, 'server', updated_at, avatar_hash FROM {table} WHERE identity LIKE $suffix LIMIT 1"
                    : $"SELECT contact_id, display_name, avatar_path, source, updated_at, NULL FROM {table} WHERE identity LIKE $suffix LIMIT 1";
                fallback.Parameters.AddWithValue("$suffix", "%" + suffix);
                await using var row = await fallback.ExecuteReaderAsync(cancellationToken);
                if (await row.ReadAsync(cancellationToken))
                    return ReadContactMatch(row, originalIdentity);
            }
        }
        return null;
    }

    private static ContactMatch ReadContactMatch(SqliteDataReader row, string identity) =>
        new(
            identity,
            row.GetString(1),
            row.IsDBNull(2) ? null : row.GetString(2),
            row.GetString(3),
            row.GetInt64(4),
            row.GetString(0),
            row.IsDBNull(5) ? null : row.GetString(5));

    public Task ReplaceServerContactsAsync(IReadOnlyList<ServerContactRecord> contacts, Func<string, string?> existingAvatarPathResolver, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var tx = db.BeginTransaction();
            await using (var clear = db.CreateCommand())
            {
                clear.Transaction = tx;
                clear.CommandText = "DELETE FROM server_contacts;";
                await clear.ExecuteNonQueryAsync(ct);
            }
            var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            foreach (var contact in contacts)
            {
                if (string.IsNullOrWhiteSpace(contact.Name) || contact.Addresses.Count == 0) continue;
                var contactId = string.IsNullOrWhiteSpace(contact.Id) ? "mac:" + contact.Name.Trim().ToLowerInvariant() : contact.Id.Trim();
                var avatarPath = !string.IsNullOrWhiteSpace(contact.AvatarHash) ? existingAvatarPathResolver(contact.AvatarHash!) : null;
                foreach (var addr in contact.Addresses)
                {
                    var norm = NormalizeIdentity(addr);
                    if (string.IsNullOrWhiteSpace(norm)) continue;
                    await using var cmd = db.CreateCommand();
                    cmd.Transaction = tx;
                    cmd.CommandText = "INSERT INTO server_contacts(identity,contact_id,display_name,avatar_hash,avatar_path,updated_at) VALUES($id,$contact,$name,$hash,$avatar,$at) ON CONFLICT(identity) DO UPDATE SET contact_id=excluded.contact_id,display_name=excluded.display_name,avatar_hash=excluded.avatar_hash,avatar_path=excluded.avatar_path,updated_at=excluded.updated_at";
                    cmd.Parameters.AddWithValue("$id", norm);
                    cmd.Parameters.AddWithValue("$contact", contactId);
                    cmd.Parameters.AddWithValue("$name", contact.Name.Trim());
                    cmd.Parameters.AddWithValue("$hash", (object?)contact.AvatarHash ?? DBNull.Value);
                    cmd.Parameters.AddWithValue("$avatar", (object?)avatarPath ?? DBNull.Value);
                    cmd.Parameters.AddWithValue("$at", now);
                    await cmd.ExecuteNonQueryAsync(ct);
                }
            }
            await tx.CommitAsync(ct);
        }, cancellationToken);

    public Task SetServerContactAvatarPathAsync(string avatarHash, string avatarPath, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "UPDATE server_contacts SET avatar_path=$path WHERE avatar_hash=$hash";
            cmd.Parameters.AddWithValue("$path", avatarPath);
            cmd.Parameters.AddWithValue("$hash", avatarHash);
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

    public Task ClearServerContactsAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync((db, ct) => ExecuteAsync(db, "DELETE FROM server_contacts;", ct), cancellationToken);

    public Task<int> GetServerContactCountAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT COUNT(DISTINCT contact_id) FROM server_contacts;";
            var result = await cmd.ExecuteScalarAsync(ct);
            return result is long count ? (int)count : 0;
        }, cancellationToken);

    public Task ClearContactsBySourceAsync(string source, CancellationToken cancellationToken = default) =>
        WithDbAsync(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "DELETE FROM contacts WHERE source=$source";
            cmd.Parameters.AddWithValue("$source", source);
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

    public Task ClearImportedContactsAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync((db, ct) => ExecuteAsync(db, "DELETE FROM contacts WHERE source='vcf' OR source='csv' OR source LIKE 'vcf:%';", ct), cancellationToken);

    public Task ClearAsync(CancellationToken cancellationToken = default) =>
        WithDbAsync((db, ct) => ExecuteAsync(db, "DELETE FROM messages; DELETE FROM chats; DELETE FROM settings; DELETE FROM contacts; DELETE FROM server_contacts; DELETE FROM hidden_messages; DELETE FROM hidden_chats; DELETE FROM pending_sends; DELETE FROM send_confirmations;", ct), cancellationToken);

    public Task ClearContentCacheAsync(CancellationToken cancellationToken = default, bool discardPending = false) =>
        WithDbAsync((db, ct) => ExecuteAsync(db,
            $"DELETE FROM messages; DELETE FROM chats; DELETE FROM settings WHERE key='{SettingKeys.SyncCursor}';"
            + (discardPending ? "DELETE FROM pending_sends; DELETE FROM send_confirmations;" : ""),
            ct), cancellationToken);

    private Task<IReadOnlyList<T>> ReadJsonRowsAsync<T>(string sql, CancellationToken cancellationToken) =>
        WithDbAsync<IReadOnlyList<T>>(async (db, ct) =>
        {
            await using var cmd = db.CreateCommand();
            cmd.CommandText = sql;
            var rows = new List<T>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var item = JsonSerializer.Deserialize<T>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            return rows;
        }, cancellationToken);

    private async Task EnsureInitializedAsync(CancellationToken cancellationToken) { if (!_initialized) await InitializeAsync(cancellationToken); }

    private static async Task<bool> HasColumnAsync(SqliteConnection db, string table, string column, CancellationToken cancellationToken)
    {
        await using var cmd = db.CreateCommand();
        cmd.CommandText = $"PRAGMA table_info({table})";
        await using var rows = await cmd.ExecuteReaderAsync(cancellationToken);
        while (await rows.ReadAsync(cancellationToken))
            if (rows.GetString(1).Equals(column, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    private static async Task MigrateMessageIdentityAsync(SqliteConnection db, CancellationToken cancellationToken)
    {
        var primaryKeyColumns = 0;
        await using (var cmd = db.CreateCommand())
        {
            cmd.CommandText = "PRAGMA table_info(messages)";
            await using var rows = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await rows.ReadAsync(cancellationToken)) if (rows.GetInt32(5) > 0) primaryKeyColumns++;
        }
        if (primaryKeyColumns != 1) return;
        await ExecuteAsync(db, """
            BEGIN IMMEDIATE;
            CREATE TABLE messages_route_keyed (
                guid TEXT NOT NULL,
                chat_guid TEXT NOT NULL,
                date_created INTEGER NOT NULL,
                json TEXT NOT NULL,
                PRIMARY KEY(chat_guid, guid)
            );
            INSERT OR REPLACE INTO messages_route_keyed(guid,chat_guid,date_created,json)
                SELECT guid,chat_guid,date_created,json FROM messages;
            DROP TABLE messages;
            ALTER TABLE messages_route_keyed RENAME TO messages;
            CREATE INDEX idx_messages_chat_date ON messages(chat_guid, date_created DESC);
            COMMIT;
            """, cancellationToken);
    }

    private static string NormalizeIdentity(string value)
    {
        var text = value.Trim().ToLowerInvariant();
        if (text.Contains('@')) return text;
        var digits = ExtractDigits(text);
        return digits.Length == 0 ? text : "+" + digits;
    }

    private static async Task ExecuteAsync(SqliteConnection db, string sql, CancellationToken cancellationToken)
    {
        await using var cmd = db.CreateCommand();
        cmd.CommandText = sql;
        await cmd.ExecuteNonQueryAsync(cancellationToken);
    }

    public void Dispose() => _gate.Dispose();
}

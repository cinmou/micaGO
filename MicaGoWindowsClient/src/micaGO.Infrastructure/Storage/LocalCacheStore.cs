using System.Text.Json;
using Microsoft.Data.Sqlite;
using MicaGo.Core.Models;

namespace MicaGo.Infrastructure.Storage;

public sealed class LocalCacheStore : IDisposable
{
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

    public async Task UpsertChatsAsync(IEnumerable<ChatSummary> chats, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var transaction = db.BeginTransaction();
            foreach (var chat in chats)
            {
                await using var cmd = db.CreateCommand(); cmd.Transaction = transaction;
                cmd.CommandText = "INSERT INTO chats(guid, updated_at, json) VALUES($id,$at,$json) ON CONFLICT(guid) DO UPDATE SET updated_at=excluded.updated_at,json=excluded.json";
                cmd.Parameters.AddWithValue("$id", chat.Id); cmd.Parameters.AddWithValue("$at", chat.UpdatedAt); cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(chat));
                await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
            await transaction.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task RemoveChatsAsync(IEnumerable<string> chatIds, CancellationToken cancellationToken = default)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0) return;
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var transaction = db.BeginTransaction();
            foreach (var id in distinct)
            {
                await using var cmd = db.CreateCommand(); cmd.Transaction = transaction;
                cmd.CommandText = """
                    DELETE FROM chats WHERE guid=$id;
                    DELETE FROM messages WHERE chat_guid=$id;
                    DELETE FROM pending_sends WHERE chat_guid=$id;
                    DELETE FROM send_confirmations WHERE chat_guid=$id;
                    """;
                cmd.Parameters.AddWithValue("$id", id);
                await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
            await transaction.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task UpsertMessagesAsync(IEnumerable<Message> messages, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var transaction = db.BeginTransaction();
            foreach (var message in messages.Where(item => !item.IsPending))
            {
                await ReconcilePendingSendAsync(db,transaction,message,cancellationToken);
                await using var cmd = db.CreateCommand(); cmd.Transaction = transaction;
                cmd.CommandText = "INSERT INTO messages(guid,chat_guid,date_created,json) VALUES($id,$chat,$at,$json) ON CONFLICT(chat_guid,guid) DO UPDATE SET date_created=excluded.date_created,json=excluded.json";
                cmd.Parameters.AddWithValue("$id", message.Id); cmd.Parameters.AddWithValue("$chat", message.ChatId); cmd.Parameters.AddWithValue("$at", message.DateCreated); cmd.Parameters.AddWithValue("$json", JsonSerializer.Serialize(message with{PresentationId=null}));
                await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
            await transaction.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    private static async Task ReconcilePendingSendAsync(SqliteConnection db,SqliteTransaction tx,Message server,CancellationToken ct)
    {
        if(!server.IsOutgoing)return;
        await using var claimed=db.CreateCommand();claimed.Transaction=tx;
        claimed.CommandText="SELECT temp_id FROM send_confirmations WHERE chat_guid=$chat AND server_guid=$guid";
        claimed.Parameters.AddWithValue("$chat",server.ChatId);claimed.Parameters.AddWithValue("$guid",server.Id);
        if(await claimed.ExecuteScalarAsync(ct) is not null)return;
        var pending=new List<Message>();
        await using(var query=db.CreateCommand()) {
            query.Transaction=tx;query.CommandText="SELECT json FROM pending_sends WHERE chat_guid=$chat";query.Parameters.AddWithValue("$chat",server.ChatId);
            await using var reader=await query.ExecuteReaderAsync(ct);
            while(await reader.ReadAsync(ct)) pending.Add(JsonSerializer.Deserialize<PendingSend>(reader.GetString(0))!.ToMessage());
        }
        var match=server.PresentationId is{} exact?pending.FirstOrDefault(row=>row.PresentationKey==exact):MessageSemantics.MatchingPending(pending,server);
        if(match is null)return;
        await using var command=db.CreateCommand();command.Transaction=tx;
        command.CommandText="INSERT INTO send_confirmations(chat_guid,temp_id,server_guid) VALUES($chat,$temp,$server); DELETE FROM pending_sends WHERE temp_id=$temp AND chat_guid=$chat;";
        command.Parameters.AddWithValue("$chat",server.ChatId);command.Parameters.AddWithValue("$temp",match.Id);command.Parameters.AddWithValue("$server",server.Id);
        await command.ExecuteNonQueryAsync(ct);
    }

    public async Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken cancellationToken = default) =>
        await ReadJsonRowsAsync<ChatSummary>("SELECT json FROM chats ORDER BY updated_at DESC", cancellationToken);

    public async Task<IReadOnlyList<Message>> GetMessagesAsync(string chatId, int limit = 100, int offset = 0, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT json FROM messages WHERE chat_guid=$chat ORDER BY date_created DESC LIMIT $limit OFFSET $offset";
            cmd.Parameters.AddWithValue("$chat", chatId); cmd.Parameters.AddWithValue("$limit", limit); cmd.Parameters.AddWithValue("$offset", offset);
            var rows = new List<Message>(); await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken)) { var item = JsonSerializer.Deserialize<Message>(reader.GetString(0)); if (item is not null) rows.Add(item); }
            rows.Reverse(); return rows;
        }
        finally { _gate.Release(); }
    }

    private const string HiddenFilterSql = "(guid NOT IN (SELECT guid FROM hidden_messages) AND (chat_guid || char(31) || guid) NOT IN (SELECT guid FROM hidden_messages))";
    private const string DetailCandidateSql = "(instr(json, '\"Attachments\":[{') > 0 OR instr(json, 'http://') > 0 OR instr(json, 'https://') > 0)";

    /// <summary>
    /// Paginates older locally cached messages across <paramref name="chatIds"/>.
    /// Uses <c>&lt;=</c> with <paramref name="excludeGuids"/> so bursts sharing the
    /// exact boundary millisecond are never skipped, and excludes hidden rows in SQL.
    /// </summary>
    public async Task<IReadOnlyList<Message>> GetMessagesBeforeAsync(
        IReadOnlyList<string> chatIds,
        long beforeDateCreated,
        int limit = 50,
        CancellationToken cancellationToken = default,
        IReadOnlyCollection<string>? excludeGuids = null)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0 || limit <= 0) return [];
        var excluded = excludeGuids?.Where(g => !string.IsNullOrWhiteSpace(g)).Distinct(StringComparer.Ordinal).ToArray() ?? [];
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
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
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            rows.Reverse();
            return rows;
        }
        finally { _gate.Release(); }
    }

    /// <summary>
    /// Reads candidate media/file/link messages across <paramref name="chatIds"/>
    /// using the partial detail index, avoiding full-history JSON deserialization.
    /// </summary>
    public async Task<IReadOnlyList<Message>> GetThreadDetailCandidatesAsync(
        IReadOnlyList<string> chatIds,
        int limit = 250,
        CancellationToken cancellationToken = default,
        int offset = 0)
    {
        var distinct = chatIds.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if (distinct.Length == 0 || limit <= 0) return [];
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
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
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is not null) rows.Add(item);
            }
            return rows;
        }
        finally { _gate.Release(); }
    }

    /// <summary>
    /// Searches locally cached messages (visible text or attachment filename),
    /// optionally scoped to <paramref name="chatIds"/>, newest first.
    /// </summary>
    public async Task<IReadOnlyList<Message>> SearchMessagesLocalAsync(
        string query,
        IReadOnlyList<string>? chatIds = null,
        int limit = 50,
        CancellationToken cancellationToken = default)
    {
        var trimmed = query.Trim();
        if (trimmed.Length == 0 || limit <= 0) return [];
        var distinct = chatIds?.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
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
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken) && matches.Count < limit)
            {
                var item = JsonSerializer.Deserialize<Message>(reader.GetString(0));
                if (item is null || item.IsRetracted || item.IsReaction) continue;
                var visible = MessageSemantics.VisibleText(item.Text);
                var matchedText = visible.Contains(trimmed, StringComparison.OrdinalIgnoreCase);
                var matchedAttachment = item.Media.Any(a => a.FileName.Contains(trimmed, StringComparison.OrdinalIgnoreCase));
                if (matchedText || matchedAttachment) matches.Add(item);
            }
            return matches;
        }
        finally { _gate.Release(); }
    }

    public async Task<string?> GetSettingAsync(string key, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try { await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await using var cmd = db.CreateCommand(); cmd.CommandText = "SELECT value FROM settings WHERE key=$key"; cmd.Parameters.AddWithValue("$key", key); return await cmd.ExecuteScalarAsync(cancellationToken) as string; }
        finally { _gate.Release(); }
    }

    public async Task SetSettingAsync(string key, string value, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try { await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await using var cmd = db.CreateCommand(); cmd.CommandText = "INSERT INTO settings(key,value) VALUES($key,$value) ON CONFLICT(key) DO UPDATE SET value=excluded.value"; cmd.Parameters.AddWithValue("$key", key); cmd.Parameters.AddWithValue("$value", value); await cmd.ExecuteNonQueryAsync(cancellationToken); }
        finally { _gate.Release(); }
    }

    public async Task AdvanceReadWatermarkAsync(string route, long timestamp, CancellationToken cancellationToken = default)
    {
        if (timestamp <= 0) return;
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var command = db.CreateCommand();
            command.CommandText = "INSERT INTO settings(key,value) VALUES($key,$value) ON CONFLICT(key) DO UPDATE SET value=excluded.value WHERE CAST(settings.value AS INTEGER)<CAST(excluded.value AS INTEGER)";
            command.Parameters.AddWithValue("$key", "read.watermark." + route);
            command.Parameters.AddWithValue("$value", timestamp.ToString(System.Globalization.CultureInfo.InvariantCulture));
            await command.ExecuteNonQueryAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task DeleteMessageAsync(string chatGuid,string guid, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try { await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await using var cmd = db.CreateCommand(); cmd.CommandText = "DELETE FROM messages WHERE chat_guid=$chat AND guid=$id"; cmd.Parameters.AddWithValue("$chat",chatGuid);cmd.Parameters.AddWithValue("$id", guid); await cmd.ExecuteNonQueryAsync(cancellationToken); }
        finally { _gate.Release(); }
    }

    public async Task UpsertPendingSendAsync(PendingSend upload,CancellationToken cancellationToken=default)
    {
        await WritePendingSendAsync(upload,true,cancellationToken);
    }
    public Task UpdatePendingSendAsync(PendingSend upload,CancellationToken cancellationToken=default)=>WritePendingSendAsync(upload,false,cancellationToken);
    private async Task WritePendingSendAsync(PendingSend upload,bool insert,CancellationToken ct) {
        await EnsureInitializedAsync(ct);await _gate.WaitAsync(ct);
        try {
            await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(ct);await using var cmd=db.CreateCommand();
            cmd.CommandText=insert?
                "INSERT INTO pending_sends(temp_id,chat_guid,date_created,json) SELECT $id,$chat,$at,$json WHERE NOT EXISTS(SELECT 1 FROM send_confirmations WHERE chat_guid=$chat AND temp_id=$id) ON CONFLICT(temp_id) DO UPDATE SET json=excluded.json,date_created=excluded.date_created":
                "UPDATE pending_sends SET json=$json,date_created=$at WHERE temp_id=$id AND chat_guid=$chat";
            cmd.Parameters.AddWithValue("$id",upload.TempId);cmd.Parameters.AddWithValue("$chat",upload.ChatId);cmd.Parameters.AddWithValue("$at",upload.DateCreated);cmd.Parameters.AddWithValue("$json",JsonSerializer.Serialize(upload));
            await cmd.ExecuteNonQueryAsync(ct);
        }finally{_gate.Release();}
    }
    public async Task<IReadOnlyList<PendingSend>> GetPendingSendsAsync(string? chatId=null,CancellationToken cancellationToken=default)
    {
        await EnsureInitializedAsync(cancellationToken);await _gate.WaitAsync(cancellationToken);try{await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);await using var cmd=db.CreateCommand();cmd.CommandText="SELECT json FROM pending_sends WHERE ($chat IS NULL OR chat_guid=$chat) ORDER BY date_created";cmd.Parameters.AddWithValue("$chat",(object?)chatId??DBNull.Value);var rows=new List<PendingSend>();await using var reader=await cmd.ExecuteReaderAsync(cancellationToken);while(await reader.ReadAsync(cancellationToken)){var row=JsonSerializer.Deserialize<PendingSend>(reader.GetString(0));if(row is not null)rows.Add(row);}return rows;}finally{_gate.Release();}
    }
    public async Task DeletePendingSendAsync(string tempId,CancellationToken cancellationToken=default)
    {
        await EnsureInitializedAsync(cancellationToken);await _gate.WaitAsync(cancellationToken);try{await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);await using var cmd=db.CreateCommand();cmd.CommandText="DELETE FROM pending_sends WHERE temp_id=$id";cmd.Parameters.AddWithValue("$id",tempId);await cmd.ExecuteNonQueryAsync(cancellationToken);}finally{_gate.Release();}
    }

    public async Task<bool> ReplaceFailedPendingSendAsync(PendingSend previous, PendingSend next, CancellationToken ct=default)
    {
        await EnsureInitializedAsync(ct); await _gate.WaitAsync(ct);
        try {
            await using var db=new SqliteConnection(_connectionString); await db.OpenAsync(ct);
            await using var cmd=db.CreateCommand();
            cmd.CommandText="UPDATE pending_sends SET temp_id=$next,date_created=$at,json=$json WHERE temp_id=$old AND chat_guid=$chat AND json_extract(json,'$.State')='failed'";
            cmd.Parameters.AddWithValue("$next",next.TempId);cmd.Parameters.AddWithValue("$at",next.DateCreated);cmd.Parameters.AddWithValue("$json",JsonSerializer.Serialize(next));
            cmd.Parameters.AddWithValue("$old",previous.TempId);cmd.Parameters.AddWithValue("$chat",previous.ChatId);
            return await cmd.ExecuteNonQueryAsync(ct)==1;
        } finally { _gate.Release(); }
    }

    public async Task HideMessagesAsync(IEnumerable<string> guids, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var tx = db.BeginTransaction();
            var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            foreach (var guid in guids.Where(value => !string.IsNullOrWhiteSpace(value)))
            {
                await using var cmd = db.CreateCommand(); cmd.Transaction = tx;
                cmd.CommandText = "INSERT INTO hidden_messages(guid,hidden_at) VALUES($id,$at) ON CONFLICT(guid) DO NOTHING";
                cmd.Parameters.AddWithValue("$id", guid); cmd.Parameters.AddWithValue("$at", now);
                await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
            await tx.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task ApplyMessageVisibilityAsync(IEnumerable<string> keys, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString);
            await db.OpenAsync(cancellationToken);
            await using var tx = db.BeginTransaction();
            await using (var clear = db.CreateCommand()) { clear.Transaction = tx; clear.CommandText = "DELETE FROM hidden_messages"; await clear.ExecuteNonQueryAsync(cancellationToken); }
            foreach (var key in keys)
            {
                await using var command = db.CreateCommand(); command.Transaction = tx;
                command.CommandText = "INSERT INTO hidden_messages(guid,hidden_at) VALUES($key,$at)";
                command.Parameters.AddWithValue("$key", key);
                command.Parameters.AddWithValue("$at", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
                await command.ExecuteNonQueryAsync(cancellationToken);
            }
            await tx.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task<IReadOnlySet<string>> GetHiddenMessageKeysAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand(); cmd.CommandText = "SELECT guid FROM hidden_messages";
            var rows = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken)) rows.Add(reader.GetString(0));
            return rows;
        }
        finally { _gate.Release(); }
    }

    public async Task<IReadOnlyList<Message>> GetHiddenMessagesAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);
            await using var cmd=db.CreateCommand();cmd.CommandText="SELECT DISTINCT m.json,h.guid FROM hidden_messages h LEFT JOIN messages m ON h.guid=(m.chat_guid || char(31) || m.guid) OR (instr(h.guid,char(31))=0 AND h.guid=m.guid) ORDER BY h.hidden_at DESC";
            var rows=new List<Message>();await using var reader=await cmd.ExecuteReaderAsync(cancellationToken);
            while(await reader.ReadAsync(cancellationToken)) {
                if(!reader.IsDBNull(0)) { var row=JsonSerializer.Deserialize<Message>(reader.GetString(0));if(row is not null)rows.Add(row); }
                else { var parts=reader.GetString(1).Split('\u001f');if(parts.Length==2) rows.Add(new Message(parts[1],parts[0],string.Empty,string.Empty,false,MessageDeliveryState.Sent)); }
            }
            return rows;
        }
        finally{_gate.Release();}
    }

    public async Task<int> RestoreHiddenMessagesAsync(IEnumerable<string> guids,CancellationToken cancellationToken=default)
    {
        var ids=guids.Where(value=>!string.IsNullOrWhiteSpace(value)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();if(ids.Length==0)return 0;
        await EnsureInitializedAsync(cancellationToken);await _gate.WaitAsync(cancellationToken);
        try{await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);await using var tx=db.BeginTransaction();var restored=0;foreach(var guid in ids){await using var cmd=db.CreateCommand();cmd.Transaction=tx;cmd.CommandText="DELETE FROM hidden_messages WHERE guid=$id";cmd.Parameters.AddWithValue("$id",guid);restored+=await cmd.ExecuteNonQueryAsync(cancellationToken);}await tx.CommitAsync(cancellationToken);return restored;}
        finally{_gate.Release();}
    }

    public async Task<IReadOnlySet<string>> GetHiddenChatGuidsAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand(); cmd.CommandText = "SELECT guid FROM hidden_chats";
            var rows = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken)) rows.Add(reader.GetString(0));
            return rows;
        }
        finally { _gate.Release(); }
    }

    public async Task<IReadOnlyDictionary<string, string>> GetAllSettingsAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand(); cmd.CommandText = "SELECT key,value FROM settings";
            var rows = new Dictionary<string, string>();
            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken)) rows[reader.GetString(0)] = reader.GetString(1);
            return rows;
        }
        finally { _gate.Release(); }
    }

    public async Task UpsertContactsAsync(IEnumerable<ContactMatch> contacts, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await using var tx = db.BeginTransaction();
            foreach (var contact in contacts)
            {
                await using var cmd = db.CreateCommand(); cmd.Transaction = tx; cmd.CommandText = "INSERT INTO contacts(identity,contact_id,display_name,avatar_path,source,updated_at) VALUES($id,$contact,$name,$avatar,$source,$at) ON CONFLICT(identity) DO UPDATE SET contact_id=excluded.contact_id,display_name=excluded.display_name,avatar_path=excluded.avatar_path,source=excluded.source,updated_at=excluded.updated_at";
                cmd.Parameters.AddWithValue("$id", NormalizeIdentity(contact.Identity)); cmd.Parameters.AddWithValue("$contact", contact.ContactId); cmd.Parameters.AddWithValue("$name", contact.DisplayName); cmd.Parameters.AddWithValue("$avatar", (object?)contact.AvatarPath ?? DBNull.Value); cmd.Parameters.AddWithValue("$source", contact.Source); cmd.Parameters.AddWithValue("$at", contact.UpdatedAt); await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
            await tx.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task<ContactMatch?> ResolveContactAsync(string identity, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            var normalized = NormalizeIdentity(identity);
            var local = await QueryContactRowAsync(db, "contacts", normalized, identity, hasAvatarHash: false, cancellationToken);
            var server = await QueryContactRowAsync(db, "server_contacts", normalized, identity, hasAvatarHash: true, cancellationToken);
            if (local is not null)
            {
                var avatarPath = !string.IsNullOrWhiteSpace(local.AvatarPath) && File.Exists(local.AvatarPath)
                    ? local.AvatarPath
                    : server?.AvatarPath;
                var avatarHash = string.IsNullOrWhiteSpace(avatarPath) ? server?.AvatarHash : null;
                return local with { AvatarPath = avatarPath, AvatarHash = avatarHash };
            }
            return server;
        }
        finally { _gate.Release(); }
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
        // Last-10-digits phone fallback when country codes differ between chat.db and Contacts.
        if (!normalized.Contains('@'))
        {
            var digits = new string(normalized.Where(char.IsDigit).ToArray());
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

    public async Task ReplaceServerContactsAsync(IReadOnlyList<ServerContactRecord> contacts, Func<string, string?> existingAvatarPathResolver, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var tx = db.BeginTransaction();
            await using (var clear = db.CreateCommand())
            {
                clear.Transaction = tx;
                clear.CommandText = "DELETE FROM server_contacts;";
                await clear.ExecuteNonQueryAsync(cancellationToken);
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
                    await cmd.ExecuteNonQueryAsync(cancellationToken);
                }
            }
            await tx.CommitAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task SetServerContactAvatarPathAsync(string avatarHash, string avatarPath, CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "UPDATE server_contacts SET avatar_path=$path WHERE avatar_hash=$hash";
            cmd.Parameters.AddWithValue("$path", avatarPath);
            cmd.Parameters.AddWithValue("$hash", avatarHash);
            await cmd.ExecuteNonQueryAsync(cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task ClearServerContactsAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await ExecuteAsync(db, "DELETE FROM server_contacts;", cancellationToken);
        }
        finally { _gate.Release(); }
    }

    public async Task<int> GetServerContactCountAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            await using var cmd = db.CreateCommand();
            cmd.CommandText = "SELECT COUNT(DISTINCT contact_id) FROM server_contacts;";
            var result = await cmd.ExecuteScalarAsync(cancellationToken);
            return result is long count ? (int)count : 0;
        }
        finally { _gate.Release(); }
    }

    public async Task ClearContactsBySourceAsync(string source,CancellationToken cancellationToken=default)
    {
        await EnsureInitializedAsync(cancellationToken);await _gate.WaitAsync(cancellationToken);
        try{await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);await using var cmd=db.CreateCommand();cmd.CommandText="DELETE FROM contacts WHERE source=$source";cmd.Parameters.AddWithValue("$source",source);await cmd.ExecuteNonQueryAsync(cancellationToken);}
        finally{_gate.Release();}
    }

    public async Task ClearImportedContactsAsync(CancellationToken cancellationToken=default)
    {
        await EnsureInitializedAsync(cancellationToken);await _gate.WaitAsync(cancellationToken);
        try{await using var db=new SqliteConnection(_connectionString);await db.OpenAsync(cancellationToken);await using var cmd=db.CreateCommand();cmd.CommandText="DELETE FROM contacts WHERE source='vcf' OR source='csv' OR source LIKE 'vcf:%';";await cmd.ExecuteNonQueryAsync(cancellationToken);}
        finally{_gate.Release();}
    }

    public async Task ClearAsync(CancellationToken cancellationToken = default)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try { await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await ExecuteAsync(db, "DELETE FROM messages; DELETE FROM chats; DELETE FROM settings; DELETE FROM contacts; DELETE FROM server_contacts; DELETE FROM hidden_messages; DELETE FROM hidden_chats; DELETE FROM pending_sends; DELETE FROM send_confirmations;", cancellationToken); }
        finally { _gate.Release(); }
    }

    public async Task ClearContentCacheAsync(CancellationToken cancellationToken = default,bool discardPending=false)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try
        {
            await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken);
            // Preferences, imported contacts, and hidden-item tombstones are
            // user data. Clearing the cache only removes reproducible rows and
            // resets the delta cursor so the next sync can rebuild them.
            await ExecuteAsync(db,"DELETE FROM messages; DELETE FROM chats; DELETE FROM settings WHERE key='sync.cursor';"+(discardPending?"DELETE FROM pending_sends; DELETE FROM send_confirmations;":""),cancellationToken);
        }
        finally { _gate.Release(); }
    }

    private async Task<IReadOnlyList<T>> ReadJsonRowsAsync<T>(string sql, CancellationToken cancellationToken)
    {
        await EnsureInitializedAsync(cancellationToken); await _gate.WaitAsync(cancellationToken);
        try { await using var db = new SqliteConnection(_connectionString); await db.OpenAsync(cancellationToken); await using var cmd = db.CreateCommand(); cmd.CommandText = sql; var rows = new List<T>(); await using var reader = await cmd.ExecuteReaderAsync(cancellationToken); while (await reader.ReadAsync(cancellationToken)) { var item = JsonSerializer.Deserialize<T>(reader.GetString(0)); if (item is not null) rows.Add(item); } return rows; }
        finally { _gate.Release(); }
    }

    private async Task EnsureInitializedAsync(CancellationToken cancellationToken) { if (!_initialized) await InitializeAsync(cancellationToken); }

    private static async Task<bool> HasColumnAsync(SqliteConnection db,string table,string column,CancellationToken cancellationToken)
    {
        await using var cmd=db.CreateCommand();cmd.CommandText=$"PRAGMA table_info({table})";
        await using var rows=await cmd.ExecuteReaderAsync(cancellationToken);
        while(await rows.ReadAsync(cancellationToken))if(rows.GetString(1).Equals(column,StringComparison.OrdinalIgnoreCase))return true;
        return false;
    }

    private static async Task MigrateMessageIdentityAsync(SqliteConnection db,CancellationToken cancellationToken)
    {
        var primaryKeyColumns=0;
        await using(var cmd=db.CreateCommand())
        {
            cmd.CommandText="PRAGMA table_info(messages)";
            await using var rows=await cmd.ExecuteReaderAsync(cancellationToken);
            while(await rows.ReadAsync(cancellationToken))if(rows.GetInt32(5)>0)primaryKeyColumns++;
        }
        if(primaryKeyColumns!=1)return;
        await ExecuteAsync(db,"""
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
            """,cancellationToken);
    }
    private static string NormalizeIdentity(string value) { var text=value.Trim().ToLowerInvariant(); if(text.Contains('@')) return text; var digits=new string(text.Where(char.IsDigit).ToArray()); return digits.Length == 0 ? text : "+" + digits; }
    private static async Task ExecuteAsync(SqliteConnection db, string sql, CancellationToken cancellationToken) { await using var cmd = db.CreateCommand(); cmd.CommandText = sql; await cmd.ExecuteNonQueryAsync(cancellationToken); }
    public void Dispose() => _gate.Dispose();
}

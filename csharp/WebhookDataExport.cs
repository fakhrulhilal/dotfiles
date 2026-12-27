#!/usr/bin/env dotnet --

#:property NoWarn=CS2002

#:include helpers/PostgreHelper.cs
#:include helpers/SqliteHelper.cs

using System.Data;
using System.Globalization;
using Dotfiles.Helpers;
using Microsoft.Data.Sqlite;
using Npgsql;

return await WebhookDataExport.RunAsync(args);

internal static class WebhookDataExport {
    public static async Task<int> RunAsync(string[] args) {
        if (args is ["--help"] or ["-h"]) {
            WriteUsage(Console.Out);
            return 0;
        }

        if (!TryParseArguments(args, out var sourceConnectionString, out var targetConnectionString)) {
            Console.Error.WriteLine("Invalid arguments.");
            WriteUsage(Console.Error);
            return 2;
        }

        sourceConnectionString ??= Environment.GetEnvironmentVariable("DATABASE_URL");
        targetConnectionString ??= Environment.GetEnvironmentVariable("SQLITE_DATABASE_URL");
        if (string.IsNullOrWhiteSpace(sourceConnectionString) ||
            string.IsNullOrWhiteSpace(targetConnectionString)) {
            Console.Error.WriteLine("Provide both database connections as options or environment variables.");
            WriteUsage(Console.Error);
            return 2;
        }

        using var cancellation = new CancellationTokenSource();
        ConsoleCancelEventHandler cancelHandler = (_, eventArgs) => {
            eventArgs.Cancel = true;
            cancellation.Cancel();
        };
        Console.CancelKeyPress += cancelHandler;
        try {
            await using var source = PostgreHelper.BuildPostgreClient(sourceConnectionString, fallbackEnvName: "") ??
                                     throw new InvalidOperationException("Could not create the PostgreSQL connection.");
            await source.EnsureOpenAsync();
            await using var sourceTransaction =
                await source.BeginTransactionAsync(IsolationLevel.RepeatableRead, cancellation.Token);

            await using var target =
                SqliteHelper.BuildSqliteClient(targetConnectionString, fallbackEnvName: "") ??
                throw new InvalidOperationException("Could not create the SQLite connection.");
            await target.EnsureOpenAsync();
            await using var targetTransaction =
                (SqliteTransaction)await target.BeginTransactionAsync(cancellation.Token);

            await EnsureTargetSchemaAsync(target, targetTransaction, cancellation.Token);
            var requestCount = await CopyRequestsAsync(
                source, sourceTransaction, target, targetTransaction, cancellation.Token);
            var configCount = await CopyConfigsAsync(
                source, sourceTransaction, target, targetTransaction, cancellation.Token);
            await targetTransaction.CommitAsync(cancellation.Token);

            Console.WriteLine($"Exported {requestCount} requests and {configCount} configs.");
            return 0;
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) {
            Console.Error.WriteLine("Export cancelled; SQLite changes were rolled back.");
            return 130;
        }
        catch (Exception exception) {
            Console.Error.WriteLine($"Export failed: {exception.Message}");
            return 1;
        }
        finally {
            Console.CancelKeyPress -= cancelHandler;
        }
    }

    private static bool TryParseArguments(string[] args, out string? sourceConnectionString,
        out string? targetConnectionString) {
        sourceConnectionString = null;
        targetConnectionString = null;
        for (var index = 0; index < args.Length; index++) {
            if (index + 1 >= args.Length) return false;
            switch (args[index]) {
                case "--source" when sourceConnectionString is null:
                    sourceConnectionString = args[++index];
                    break;
                case "--target" when targetConnectionString is null:
                    targetConnectionString = args[++index];
                    break;
                default:
                    return false;
            }
        }

        return true;
    }

    private static void WriteUsage(TextWriter output) {
        output.WriteLine("Usage: dotnet run WebhookDataExport.cs -- " +
                         "[--source <postgres-url>] [--target <sqlite-path>]");
        output.WriteLine("Defaults: DATABASE_URL for PostgreSQL, SQLITE_DATABASE_URL for SQLite.");
        output.WriteLine("The SQLite target must have both WebhookCli tables or neither, and both tables");
        output.WriteLine("must be empty.");
    }

    private static async Task EnsureTargetSchemaAsync(SqliteConnection target, SqliteTransaction transaction,
        CancellationToken cancellationToken) {
        var tables = await ReadTableNamesAsync(target, transaction, cancellationToken);
        var hasRequests = tables.Contains("requests");
        var hasConfigs = tables.Contains("configs");
        if (hasRequests != hasConfigs)
            throw new InvalidOperationException(
                "SQLite target has a partial WebhookCli schema; both 'requests' and 'configs' must exist, or neither.");

        if (!hasRequests)
            await ExecuteAsync(target, transaction,
                """
                CREATE TABLE requests (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    received_at TEXT NOT NULL DEFAULT (datetime('now')),
                    identifier TEXT NOT NULL,
                    client_ip TEXT NOT NULL,
                    headers TEXT NOT NULL,
                    body TEXT NOT NULL,
                    response TEXT NOT NULL
                );
                CREATE TABLE configs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    identifier TEXT NOT NULL,
                    signature TEXT,
                    secret TEXT,
                    created_at TEXT NOT NULL DEFAULT (datetime('now')),
                    modified_at TEXT NULL,
                    validate INTEGER NOT NULL DEFAULT 1
                );
                """, cancellationToken);

        await EnsureColumnsAsync(target, transaction, "requests",
            ["id", "received_at", "identifier", "client_ip", "headers", "body", "response"], cancellationToken);
        await EnsureColumnsAsync(target, transaction, "configs",
            ["id", "identifier", "signature", "secret", "created_at", "modified_at", "validate"],
            cancellationToken);

        await using var command = target.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            SELECT EXISTS(SELECT 1 FROM requests UNION ALL SELECT 1 FROM configs)
            """;
        if (Convert.ToInt64(await command.ExecuteScalarAsync(cancellationToken), CultureInfo.InvariantCulture) != 0)
            throw new InvalidOperationException(
                "SQLite target already contains WebhookCli records; " +
                "imports require empty 'requests' and 'configs' tables.");
    }

    private static async Task<HashSet<string>> ReadTableNamesAsync(SqliteConnection target,
        SqliteTransaction transaction, CancellationToken cancellationToken) {
        await using var command = target.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name IN ('requests', 'configs')
            """;
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var tables = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (await reader.ReadAsync(cancellationToken)) tables.Add(reader.GetString(0));
        return tables;
    }

    private static async Task EnsureColumnsAsync(SqliteConnection target, SqliteTransaction transaction,
        string table, string[] requiredColumns, CancellationToken cancellationToken) {
        await using var command = target.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = $"PRAGMA table_info({table})";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var columns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (await reader.ReadAsync(cancellationToken)) columns.Add(reader.GetString(1));

        var missingColumns = requiredColumns.Where(column => !columns.Contains(column)).ToArray();
        if (missingColumns.Length > 0)
            throw new InvalidOperationException(
                $"SQLite table '{table}' is missing required columns: {string.Join(", ", missingColumns)}.");
    }

    private static async Task<long> CopyRequestsAsync(NpgsqlConnection source, NpgsqlTransaction sourceTransaction,
        SqliteConnection target, SqliteTransaction targetTransaction, CancellationToken cancellationToken) {
        await using var query = source.CreateCommand();
        query.Transaction = sourceTransaction;
        query.CommandText = """
            SELECT id, received_at, identifier, client_ip::text, headers::text, body::text, response::text
            FROM requests
            ORDER BY id
            """;
        await using var reader = await query.ExecuteReaderAsync(cancellationToken);

        await using var insert = target.CreateCommand();
        insert.Transaction = targetTransaction;
        insert.CommandText = """
            INSERT INTO requests (id, received_at, identifier, client_ip, headers, body, response)
            VALUES (@id, @received_at, @identifier, @client_ip, @headers, @body, @response)
            """;
        var id = insert.Parameters.Add("@id", SqliteType.Integer);
        var receivedAt = insert.Parameters.Add("@received_at", SqliteType.Text);
        var identifier = insert.Parameters.Add("@identifier", SqliteType.Text);
        var clientIp = insert.Parameters.Add("@client_ip", SqliteType.Text);
        var headers = insert.Parameters.Add("@headers", SqliteType.Text);
        var body = insert.Parameters.Add("@body", SqliteType.Text);
        var response = insert.Parameters.Add("@response", SqliteType.Text);
        long count = 0;

        while (await reader.ReadAsync(cancellationToken)) {
            id.Value = reader.GetInt64(0);
            receivedAt.Value = FormatTimestamp(reader.GetDateTime(1));
            identifier.Value = reader.GetString(2);
            clientIp.Value = reader.GetString(3);
            headers.Value = reader.GetString(4);
            body.Value = reader.GetString(5);
            response.Value = reader.GetString(6);
            await insert.ExecuteNonQueryAsync(cancellationToken);
            count++;
        }

        return count;
    }

    private static async Task<long> CopyConfigsAsync(NpgsqlConnection source, NpgsqlTransaction sourceTransaction,
        SqliteConnection target, SqliteTransaction targetTransaction, CancellationToken cancellationToken) {
        await using var query = source.CreateCommand();
        query.Transaction = sourceTransaction;
        query.CommandText = """
            SELECT id, identifier, validate, signature::text, secret::text, created_at, modified_at
            FROM configs
            ORDER BY id
            """;
        await using var reader = await query.ExecuteReaderAsync(cancellationToken);

        await using var insert = target.CreateCommand();
        insert.Transaction = targetTransaction;
        insert.CommandText = """
            INSERT INTO configs (id, identifier, validate, signature, secret, created_at, modified_at)
            VALUES (@id, @identifier, @validate, @signature, @secret, @created_at, @modified_at)
            """;
        var id = insert.Parameters.Add("@id", SqliteType.Integer);
        var identifier = insert.Parameters.Add("@identifier", SqliteType.Text);
        var validate = insert.Parameters.Add("@validate", SqliteType.Integer);
        var signature = insert.Parameters.Add("@signature", SqliteType.Text);
        var secret = insert.Parameters.Add("@secret", SqliteType.Text);
        var createdAt = insert.Parameters.Add("@created_at", SqliteType.Text);
        var modifiedAt = insert.Parameters.Add("@modified_at", SqliteType.Text);
        long count = 0;

        while (await reader.ReadAsync(cancellationToken)) {
            id.Value = reader.GetInt64(0);
            identifier.Value = reader.GetString(1);
            validate.Value = reader.GetBoolean(2) ? 1 : 0;
            signature.Value = reader.IsDBNull(3) ? DBNull.Value : reader.GetString(3);
            secret.Value = reader.IsDBNull(4) ? DBNull.Value : reader.GetString(4);
            createdAt.Value = FormatTimestamp(reader.GetDateTime(5));
            modifiedAt.Value = reader.IsDBNull(6) ? DBNull.Value : FormatTimestamp(reader.GetDateTime(6));
            await insert.ExecuteNonQueryAsync(cancellationToken);
            count++;
        }

        return count;
    }

    private static async Task ExecuteAsync(SqliteConnection target, SqliteTransaction transaction, string sql,
        CancellationToken cancellationToken) {
        await using var command = target.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        await command.ExecuteNonQueryAsync(cancellationToken);
    }

    private static string FormatTimestamp(DateTime value) => value.ToString("O", CultureInfo.InvariantCulture);
}

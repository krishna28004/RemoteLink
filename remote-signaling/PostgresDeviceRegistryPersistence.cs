using System.Text.Json;
using Npgsql;

// Render's container filesystem is ephemeral. This small single-row store keeps
// the existing atomic registry document as the durable source of truth, while
// leaving rooms, sessions, challenges, and presence in memory.
internal sealed class PostgresDeviceRegistryPersistence : IDeviceRegistryPersistence, IDisposable
{
    private const string TableName = "remotelink_device_registry";
    private readonly NpgsqlDataSource dataSource;

    public PostgresDeviceRegistryPersistence(string connectionString, string? legacyRegistryPath)
    {
        var settings = new NpgsqlConnectionStringBuilder(connectionString)
        {
            SslMode = SslMode.VerifyFull,
            MaxPoolSize = 4,
            Timeout = 15,
            CommandTimeout = 15
        };
        dataSource = NpgsqlDataSource.Create(settings);
        Initialize(legacyRegistryPath);
    }

    public string Load()
    {
        using var connection = dataSource.OpenConnection();
        using var command = connection.CreateCommand();
        command.CommandText = $"SELECT document::text FROM {TableName} WHERE singleton = 1";
        return command.ExecuteScalar() as string ??
            throw new InvalidDataException("The durable device registry row is missing; refusing to start with empty authorization state.");
    }

    public void Save(string document)
    {
        ValidateDocument(document);
        using var connection = dataSource.OpenConnection();
        using var command = connection.CreateCommand();
        command.CommandText = $"""
            INSERT INTO {TableName} (singleton, document, updated_at)
            VALUES (1, CAST(@document AS jsonb), now())
            ON CONFLICT (singleton) DO UPDATE
            SET document = EXCLUDED.document, updated_at = EXCLUDED.updated_at
            """;
        command.Parameters.AddWithValue("document", document);
        command.ExecuteNonQuery();
    }

    public bool CheckAvailability()
    {
        try
        {
            using var connection = dataSource.OpenConnection();
            using var command = connection.CreateCommand();
            command.CommandText = $"SELECT EXISTS (SELECT 1 FROM {TableName} WHERE singleton = 1)";
            return command.ExecuteScalar() is true;
        }
        catch (Exception error) when (error is NpgsqlException or TimeoutException or InvalidOperationException)
        {
            return false;
        }
    }

    public void Dispose() => dataSource.Dispose();

    private void Initialize(string? legacyRegistryPath)
    {
        using var connection = dataSource.OpenConnection();
        using var transaction = connection.BeginTransaction();
        // Serialize first-time initialization so simultaneous container starts
        // cannot both observe an empty table and race to insert the singleton.
        using (var lockCommand = connection.CreateCommand())
        {
            lockCommand.Transaction = transaction;
            lockCommand.CommandText = "SELECT pg_advisory_xact_lock(1380733765, 1)";
            lockCommand.ExecuteScalar();
        }
        using (var existedCommand = connection.CreateCommand())
        {
            existedCommand.Transaction = transaction;
            existedCommand.CommandText = "SELECT to_regclass('public.remotelink_device_registry') IS NOT NULL";
            bool existed = (bool)(existedCommand.ExecuteScalar() ?? false);

            using var createCommand = connection.CreateCommand();
            createCommand.Transaction = transaction;
            createCommand.CommandText = $"""
                CREATE TABLE IF NOT EXISTS {TableName} (
                    singleton smallint PRIMARY KEY CHECK (singleton = 1),
                    document jsonb NOT NULL CHECK (jsonb_typeof(document) = 'object'),
                    updated_at timestamptz NOT NULL DEFAULT now()
                )
                """;
            createCommand.ExecuteNonQuery();

            using var readCommand = connection.CreateCommand();
            readCommand.Transaction = transaction;
            readCommand.CommandText = $"SELECT document::text FROM {TableName} WHERE singleton = 1";
            if (readCommand.ExecuteScalar() is string)
            {
                transaction.Commit();
                return;
            }
            if (existed)
                throw new InvalidDataException("The durable device registry table exists but its singleton row is missing; refusing to reset trust and revocation state.");
        }

        string initialDocument = "{}";
        if (!string.IsNullOrWhiteSpace(legacyRegistryPath) && File.Exists(legacyRegistryPath))
            initialDocument = File.ReadAllText(legacyRegistryPath);
        ValidateDocument(initialDocument);
        using var insertCommand = connection.CreateCommand();
        insertCommand.Transaction = transaction;
        insertCommand.CommandText = $"INSERT INTO {TableName} (singleton, document) VALUES (1, CAST(@document AS jsonb))";
        insertCommand.Parameters.AddWithValue("document", initialDocument);
        insertCommand.ExecuteNonQuery();
        transaction.Commit();
    }

    private static void ValidateDocument(string document)
    {
        try
        {
            using var parsed = JsonDocument.Parse(document);
            if (parsed.RootElement.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException("The device registry must be a JSON object.");
        }
        catch (JsonException error)
        {
            throw new InvalidDataException("The device registry JSON is invalid; refusing to replace durable trust state.", error);
        }
    }
}

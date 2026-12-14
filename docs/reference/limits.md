# Driver support and limits

## Authentication

| Driver | Supported methods |
|---|---|
| SQLite | Local database file or private in-memory database |
| MySQL and MariaDB | `mysql_native_password` and `caching_sha2_password` |
| PostgreSQL | SCRAM-SHA-256, MD5, password authentication and login without a password |

MySQL full password exchange and PostgreSQL cleartext password authentication require TLS or a trusted Unix socket. PostgreSQL SCRAM accepts 4,096 to 100,000 iterations and uses password bytes as supplied. SASLprep normalization and channel binding are unsupported.

## Query limits

| Boundary | Behavior |
|---|---|
| Statements | One per call. Multiple result sets are unsupported. |
| Parameters | Up to 65,535 scalar values. Driver and engine limits also apply. |
| MySQL and MariaDB | Each payload must fit a single packet of at most 16,777,214 bytes. |
| PostgreSQL | Each protocol message body is limited to 64 MiB. |
| Rows | The client buffers the result in memory. Use a SQL limit or page by a stable key for large reads. |
| Bulk transfers | MySQL `LOCAL INFILE` and PostgreSQL `COPY` streams are unsupported. |
| Transactions | One active transaction per connection. Nested helper calls are rejected. |
| Concurrency | One operation per async connection. Use separate sessions for independent work. |

The packet and message limits apply to individual protocol units. A result containing many rows can use substantially more memory than one packet. Async SQLite also transfers the result from its worker to the application.

## Driver behavior

- **SQLite** prepares, binds, steps and finalizes each statement. Sync calls run in process. Async calls use a persistent SQGI worker per connection.
- **MySQL and MariaDB** use text queries without parameters. Parameterized calls prepare a server-side statement, execute it and close it.
- **PostgreSQL** uses the extended query protocol with the unnamed statement and portal. Parameters and results use text format.

See [results and data types](results.md) for conversions and [run the tests](../contributing/testing.md) for the versions exercised.

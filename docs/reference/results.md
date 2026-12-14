# Results and data types

## Result table

`db.execute` returns a table with four fields. An async call resolves to the same table.

| Field | Meaning |
|---|---|
| `columns` | Array of column names in result order, adjusted for duplicates |
| `rows` | Array of tables keyed by those names. SQL NULL is Squirrel `null`. |
| `affectedRows` | Driver-reported row count for a change, otherwise zero |
| `insertId` | Generated ID reported by MySQL or MariaDB, otherwise `null` |

Use `result.rows.len()` to count returned rows. A `SELECT` can return many rows with `affectedRows` equal to zero. PostgreSQL derives the count from `INSERT`, `UPDATE`, `DELETE` and `MERGE` command tags. SQLite checks for new changes during the statement, so a later read does not repeat the previous write count.

For PostgreSQL and SQLite use [`RETURNING`](../guides/queries.md#read-a-generated-id) to retrieve generated keys.

## Duplicate names

Each result keeps the first occurrence of a column name and appends a numeric suffix to later occurrences. sqsql skips names already in use. For example, given

~~~sql
SELECT 1 AS x, 2 AS x_2, 3 AS x, 4 AS x, 5 AS x_2
~~~

the column array is `["x", "x_2", "x_3", "x_4", "x_2_2"]`. For joins, explicit aliases such as `book_id` and `author_id` keep the keys independent of projection order.

## Bound values

Pass a positional array with up to 65,535 entries. Supported types are `null`, `bool`, `integer`, `float` and `string`. Tables, nested arrays and objects are rejected. The server or SQLite build can impose a lower limit.

| Driver | Placeholder | How values are sent |
|---|---|---|
| SQLite | `?` | Native bindings. Booleans become 0 or 1 and strings bind as TEXT with an explicit byte count. |
| MySQL and MariaDB | `?` | Binary parameters on a server-side prepared statement. Booleans use 0 or 1. |
| PostgreSQL | `$1`, `$2`, … | Text parameters with server-side type inference. Use a cast such as `$1::bigint` when the type is ambiguous. |

## Numbers

| Database value | Squirrel result |
|---|---|
| SQLite INTEGER and common server integer types | `integer` within the signed 64-bit range |
| MySQL or MariaDB unsigned integer above 9,223,372,036,854,775,807 | Decimal `string` |
| SQLite REAL and ordinary server floating-point values | `float` |
| PostgreSQL floating-point `NaN`, `Infinity` and `-Infinity` | `string` |
| PostgreSQL NUMERIC and MySQL or MariaDB DECIMAL | `string` to preserve decimal digits |
| PostgreSQL boolean | `bool` |

SQLite converts each value according to its actual storage class. A declared column type alone does not determine the returned Squirrel type.

!!! note "Large unsigned MySQL parameters"
    Bind a decimal string directly to a `BIGINT UNSIGNED` column. With MySQL 8.4.13, `CAST(? AS UNSIGNED)` truncated `"18446744073709551615"` to the signed maximum in our test. `CAST(CAST(? AS CHAR) AS UNSIGNED)` preserved the full value on both tested servers.

## Strings, binary data and dates

SQLite returns TEXT and BLOB values as byte-preserving Squirrel strings. MySQL and MariaDB strings can also carry zero bytes. PostgreSQL text parameters reject embedded NUL. PostgreSQL types outside the converted numeric and boolean types retain their text representation, including `bytea`.

Server dates and times are strings. SQL NULL and the empty string remain distinct. Use [`one` to distinguish a null column from no matching row](../guides/queries.md#read-a-value-or-a-row).

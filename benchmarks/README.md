# PostgreSQL book lookup benchmark

`books.nut` runs the SQGI application with Squeeze and sqsql. The independent Go module in `go/` provides an equivalent application and an optional HTTPS reverse proxy. The Express application in `express/` uses Node.js and the `pg` driver. Each implementation has its own dependencies.

All three applications return the same bytes for `GET /bench/ping` and `GET /bench/books/42`. The first endpoint serializes a fixed book. The second performs one indexed query with a bound integer on every request. Each uses eight lazy connections, a queue of up to 16 waiters, and no statement or result cache. The Go application uses pgx's `QueryExecModeExec`. Express passes a SQL string and values to `pg` without a statement name. Both match the extended protocol used by sqsql. The database timing header excludes waiting for a pool slot. Initial connection setup is included by sqsql and excluded by pgx and pg, so warm all apps before measuring.

## Build a profiled SQGI executable

On Linux with GCC and SQGI's build dependencies, run the following from the sqsql checkout. The script expects adjacent `sqgi` and `squeeze` source trees. Set `SQGI_SOURCE` or `SQUEEZE_SOURCE` to override either location.

```sh
benchmarks/sqgi/build-profiled.sh
```

The script builds SQGI twice in a fresh folder under `build/`. The first build collects GCC profiles from HTTP parsing and serialization, binary field reads, coroutine tests and GIO memory streams. It exercises both JIT modes. The second build uses those profiles and link-time optimization, repeats the checks and prints the executable path. Training runs entirely locally without a web server or database. Nothing is installed. To use a specific empty build directory, pass its path as the only argument.

The default module prefix is `/usr/local`. For the test host's packaged layout, use `SQGI_PREFIX=/usr`. Profile data is specific to the build and these workloads. Record the compiler, source revisions and JIT settings alongside any comparison. The training timings include instrumentation and warm caches. Measure the finished executable separately against the live database.

## Local setup

Use a disposable database with permission to create the `public.books` table. The 10,000-row fixture refuses to replace an existing table. The server role only needs permission to connect, use the schema and select from the table.

For a local comparison on Linux, configure PostgreSQL's Unix socket directory and a dedicated database. The following example assumes your local role can create a test database and connect to it.

```sh
export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER="$(id -un)" PGDATABASE=sqsql_books
createdb "$PGDATABASE"
psql -v ON_ERROR_STOP=1 -f benchmarks/books.sql
```

With SQGI, Squeeze and sqsql installed, start the Squirrel app on loopback.

```sh
BOOKS_PORT=18081 sqgi benchmarks/books.nut
```

In another terminal with the same database environment, build the Go app using Go 1.26. The opt-in integration test reads the fixture through an in-process HTTPS proxy. The default tests need no PostgreSQL server.

```sh
cd benchmarks/go
go test ./...
BOOKS_TEST=1 go test -race -count=1 ./...
go vet ./...
go build -trimpath -o /tmp/bookbench .
/tmp/bookbench -port 18082
```

For Express, use nvm from another terminal with the same database environment. The included `.nvmrc` pins the Node release used for the comparison. The live test needs the books fixture. The server listens on loopback.

```sh
cd benchmarks/express
nvm install
nvm use
npm ci --ignore-scripts
npm test
BOOKS_TEST=1 npm test
NODE_ENV=production BOOKS_PORT=18083 node server.js
```

To include two static routes, point `BOOKS_WWW` in the Squirrel and Express processes and `-www` in the Go process at a directory containing `index.html` and `style.css`. Each service reads these files once on startup.

## Compare the apps

Check the responses and `Server-Timing` before collecting data. Use the same client machine, protocol, endpoint, concurrency and sample size for each measurement. Use a PostgreSQL connection limit that accommodates all active pools or run one app at a time. The local example uses hey with HTTP/1.1 connection reuse.

```sh
for port in 18081 18082 18083; do
    url="http://127.0.0.1:$port/bench"
    curl -i "$url/books/42"
    curl -i "$url/books/43"
    hey -n 320 -c 16 -t 5 "$url/books/42"
    for round in 1 2 3; do
        hey -n 3200 -c 16 -t 5 "$url/books/42"
        hey -n 1600 -c 16 -t 5 "$url/ping"
    done
done
```

For public HTTPS comparisons on a dedicated test machine, keep the application on loopback and run one proxy at a time. Configure Squeeze to forward to the selected port with `pool = 8`, `preserveHost = false`, `cookies = false` and `compression = true`. The Go proxy uses `-proxy-host HOST -port PORT -tls-dir DIR`. It binds ports 443 and 80, reads `fullchain.pem` and `privkey.pem` from that directory and redirects HTTP to HTTPS. Use a service account with permission to bind those ports. This is a test fixture with no certificate management or general site configuration.

All three benchmark apps use a 3,000 requests/s budget with a 3,200-request burst. The Go proxy has the same global budget, eight concurrent HTTP/2 streams per connection and up to eight idle upstream connections. Express and both Go processes match Squeeze's 100-request HTTP/1.1 connection lifetime. A Squeeze proxy's normal limits may reject requests below these rates. Record any test overrides and restore them afterwards.

To isolate backend performance, hold the HTTPS proxy constant and change only the app listening on port 18081. The Express comparison used the same Go proxy for all three backends. A full-stack Squeeze run includes the cost of the Squeeze proxy, so report it separately.

For the public comparison, use 16 workers for HTTP/1.1 and eight with `hey -h2` for HTTP/2. Include a fixed-size 8,000-request HTTP/1.1 sample. Count only successful responses in throughput, include any missing attempts, and report latency percentiles alongside CPU use. A network round trip limits the rate of a fixed number of outstanding requests. To locate a CPU bottleneck, divide CPU time used by each service by successful responses and repeat with just one tier replaced.

## Measure the database clients alone

Set `PGHOST`, `PGDATABASE` and `PGUSER` as above. Run these commands from the repository root. Both use the same SQL, validate each row and warm a single connection with 100 queries before measuring. The Squirrel script reports microseconds per query, while Go reports nanoseconds per operation.

```sh
sqgi benchmarks/lookup.nut 4000
(cd benchmarks/go && BOOKS_TEST=1 go test -run '^$' -bench '^BenchmarkLookup$' -benchtime=4000x)
```

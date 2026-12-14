#!/usr/bin/env bash
# Local development servers. Requires Linux, Docker Engine and Docker Compose v2.
set -euo pipefail
cd -- "$(dirname -- "$0")"

project="sqsql-test-$(id -u)"
overlay=()
compose() {
    docker compose --project-name "$project" --file - "${overlay[@]}" "$@" <<'YAML'
x-server: &server
  network_mode: none
  healthcheck: &ready
    interval: 2s
    timeout: 5s
    retries: 60
    start_period: 10s
    test: ["CMD-SHELL", "test -S /run/mysqld/mysqld.sock && test \"$$(cat /proc/1/comm)\" = mysqld"]
services:
  mysql:
    <<: *server
    image: mysql:8.4
    environment:
      MYSQL_RANDOM_ROOT_PASSWORD: "yes"
      MYSQL_USER: sqsql
      MYSQL_PASSWORD: sqsql_test
      MYSQL_DATABASE: sqsql
    volumes:
      - ./.sqsql-test/mysql:/run/mysqld
  mariadb:
    <<: *server
    image: mariadb:11.4
    command: ["--socket=/run/mysqld/mysqld.sock"]
    environment:
      MARIADB_RANDOM_ROOT_PASSWORD: "yes"
      MARIADB_USER: sqsql
      MARIADB_PASSWORD: sqsql_test
      MARIADB_DATABASE: sqsql
    volumes:
      - ./.sqsql-test/mariadb:/run/mysqld
    healthcheck:
      <<: *ready
      test: ["CMD-SHELL", "test -S /run/mysqld/mysqld.sock && test \"$$(cat /proc/1/comm)\" = mariadbd"]
  postgres:
    <<: *server
    image: postgres:16
    environment:
      POSTGRES_USER: sqsql
      POSTGRES_PASSWORD: sqsql_test
      POSTGRES_DB: sqsql
      POSTGRES_INITDB_ARGS: "--auth-local=scram-sha-256"
    volumes:
      - ./.sqsql-test/postgres:/var/run/postgresql
    healthcheck:
      <<: *ready
      test: ["CMD-SHELL", "test \"$$(cat /proc/1/comm)\" = postgres && pg_isready -U sqsql -d sqsql"]
YAML
}

test_tls() {
    # A separate project keeps the socket servers and their data untouched.
    mkdir -p -m 700 .sqsql-test
    work=$(mktemp -d .sqsql-test/tls.XXXXXX)
    project="sqsql-tls-$(id -u)-$$"
    overlay=(--file tests/tls.yaml)
    export SQSQL_TLS_DIR="$PWD/$work/server"
    export SQSQL_TEST_CA="$work/server/ca.pem"
    trap 'compose down --volumes || true; rm -rf -- "$work"' EXIT
    mkdir "$work/server"
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=sqsql test CA' \
        -keyout "$work/ca.key" -out "$SQSQL_TEST_CA"
    openssl req -newkey rsa:2048 -nodes -subj '/CN=localhost' \
        -keyout "$work/server/server.key" -out "$work/server.csr"
    printf 'subjectAltName=IP:127.0.0.1,DNS:localhost\nextendedKeyUsage=serverAuth\n' > "$work/extensions"
    openssl x509 -req -in "$work/server.csr" -CA "$SQSQL_TEST_CA" -CAkey "$work/ca.key" \
        -CAcreateserial -days 1 -out "$work/server/server.pem" -extfile "$work/extensions"
    # The private parent directory limits access on the host. Container UIDs differ.
    chmod 644 "$work/server/server.key"
    compose up --detach --wait --wait-timeout 180
    if [[ $1 == wine ]]; then
        for suite in tests/run.nut tests/sqlite.nut tests/async.nut tests/live.nut; do
            "${WINE:-wine}" "$SQGI_WINDOWS" "$suite"
        done
    else
        "${SQGI:-sqgi}" tests/live.nut
    fi
}

case "${1:-up}" in
    tls|wine)
        if [[ $1 == wine ]]; then
            : "${SQGI_WINDOWS:?Set SQGI_WINDOWS to the path to sqgi.exe}"
        fi
        test_tls "$1"
        ;;
    up|test)
        mkdir -p -m 700 .sqsql-test
        mkdir -p -m 755 .sqsql-test/{mysql,mariadb,postgres}
        compose up --wait --wait-timeout 180
        if [[ ${1:-up} == test ]]; then
            "${SQGI:-sqgi}" tests/live.nut
        else
            echo "Test databases are ready. Run sqgi tests/live.nut"
        fi
        ;;
    down)
        compose down --volumes
        ;;
    *)
        echo "Usage: bash test-databases.sh [up|test|down|tls|wine]" >&2
        exit 2
        ;;
esac

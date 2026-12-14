package main

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const dune = `{"id":42,"title":"Dune","year":1965}`

func TestRoutes(t *testing.T) {
	calls := 0
	app, err := app(func(_ context.Context, id int32) (book, time.Duration, error) {
		calls++
		switch id {
		case 42:
			return book{42, "Dune", 1965}, 1234 * time.Microsecond, nil
		case 43:
			return book{43, "Book 43", 1943}, time.Millisecond, nil
		case 44:
			return book{}, 0, errors.New("offline")
		default:
			return book{}, 0, pgx.ErrNoRows
		}
	}, "")
	if err != nil {
		t.Fatal(err)
	}
	for _, tt := range []struct {
		path    string
		code    int
		body    string
		queries int
	}{
		{"ping", 200, dune, 0},
		{"books/42", 200, dune, 1},
		{"books/42", 200, dune, 1},
		{"books/43", 200, `{"id":43,"title":"Book 43","year":1943}`, 1},
		{"books/44", 503, "", 1},
		{"books/10001", 404, "", 1},
		{"books/0", 400, "", 0},
		{"books/042", 400, "", 0},
		{"books/+42", 400, "", 0},
		{"books/4b", 400, "", 0},
		{"books/999999", 400, "", 0},
	} {
		before := calls
		rec := httptest.NewRecorder()
		app.ServeHTTP(rec, httptest.NewRequest("GET", "/bench/"+tt.path, nil))
		if rec.Code != tt.code || rec.Body.String() != tt.body || calls-before != tt.queries {
			t.Errorf("%s returned %d %q after %d queries", tt.path, rec.Code, rec.Body.String(), calls-before)
		}
		if rec.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s cache headers", tt.path)
		}
		if tt.path == "books/42" && rec.Header().Get("Server-Timing") != "db;dur=1.234" {
			t.Error("missing database duration")
		}
		if tt.path == "ping" && rec.Header().Get("Server-Timing") != "" {
			t.Error("unexpected database timing")
		}
	}
}

func TestProxy(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != r.Context().Value(http.LocalAddrContextKey).(net.Addr).String() || r.Header.Get("Cookie") != "" || r.Header.Get("X-Forwarded-Host") != "example.test" {
			t.Error("incorrect proxy headers")
		}
		w.Write([]byte(dune))
	}))
	defer upstream.Close()
	handler := proxyHandler("example.test", upstream.Listener.Addr().String())
	for _, tt := range []struct {
		method, host, body string
		status             int
	}{
		{"GET", "example.test", "", 200}, {"POST", "example.test", "", 405},
		{"GET", "other.test", "", 421}, {"GET", "example.test", "x", 413},
	} {
		r := httptest.NewRequest(tt.method, "https://"+tt.host+"/bench/books/42", strings.NewReader(tt.body))
		r.Header.Set("Cookie", "test=yes")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != tt.status || (tt.status == 200 && w.Body.String() != dune) {
			t.Errorf("got %d %q", w.Code, w.Body.String())
		}
	}
}

// Set BOOKS_TEST=1 and the normal PG* variables for a database seeded with books.sql.
func TestPostgres(t *testing.T) {
	if os.Getenv("BOOKS_TEST") != "1" {
		t.Skip("requires books.sql")
	}
	cfg, err := poolConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.MaxConns != 8 || cfg.ConnConfig.DefaultQueryExecMode != pgx.QueryExecModeExec {
		t.Fatal("unexpected database settings")
	}
	pool, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	app, err := app(newLookup(pool), "")
	if err != nil {
		t.Fatal(err)
	}
	origin := httptest.NewServer(app)
	defer origin.Close()
	proxy := httptest.NewTLSServer(proxyHandler("example.test", origin.Listener.Addr().String()))
	defer proxy.Close()
	for _, path := range []string{"ping", "books/42", "books/10001"} {
		req, err := http.NewRequest("GET", proxy.URL+"/bench/"+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Host = "example.test"
		res, err := proxy.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(res.Body)
		res.Body.Close()
		if err != nil {
			t.Fatal(err)
		}
		if path == "books/10001" {
			if res.StatusCode != 404 {
				t.Fatal(res.Status)
			}
		} else if res.StatusCode != 200 || string(data) != dune {
			t.Fatalf("%s %s %q", path, res.Status, data)
		}
	}
}

// BenchmarkLookup measures a warm, single PostgreSQL connection without HTTP.
func BenchmarkLookup(b *testing.B) {
	if os.Getenv("BOOKS_TEST") != "1" {
		b.Skip("requires books.sql")
	}
	cfg, err := poolConfig()
	if err != nil {
		b.Fatal(err)
	}
	ctx := b.Context()
	conn, err := pgx.ConnectConfig(ctx, cfg.ConnConfig)
	if err != nil {
		b.Fatal(err)
	}
	defer conn.Close(ctx)
	lookup := func() {
		var row book
		err := conn.QueryRow(ctx, lookupSQL, int32(42)).Scan(&row.ID, &row.Title, &row.Year)
		if err != nil || row != (book{42, "Dune", 1965}) {
			b.Fatalf("lookup returned %+v, %v", row, err)
		}
	}
	for i := 0; i < 100; i++ {
		lookup()
	}
	for b.Loop() {
		lookup()
	}
}

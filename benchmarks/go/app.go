package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const lookupSQL = "SELECT id, title, year FROM public.books WHERE id = $1::integer"

type book struct {
	ID    int32  `json:"id"`
	Title string `json:"title"`
	Year  int32  `json:"year"`
}

type lookupFunc func(context.Context, int32) (book, time.Duration, error)

func poolConfig() (*pgxpool.Config, error) {
	// Use libpq-compatible PG* environment variables for the test database.
	cfg, err := pgxpool.ParseConfig("")
	if err != nil {
		return nil, err
	}
	cfg.MinConns, cfg.MaxConns = 0, 8
	cfg.ConnConfig.ConnectTimeout = 3 * time.Second
	// Match sqsql's extended protocol with an unnamed statement on each call.
	cfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeExec
	cfg.ConnConfig.StatementCacheCapacity = 0
	cfg.ConnConfig.DescriptionCacheCapacity = 0
	return cfg, nil
}

func newLookup(pool *pgxpool.Pool) lookupFunc {
	// Eight connections plus at most sixteen queued requests.
	slots := make(chan struct{}, 24)
	return func(ctx context.Context, id int32) (book, time.Duration, error) {
		select {
		case slots <- struct{}{}:
			defer func() { <-slots }()
		default:
			return book{}, 0, errors.New("lookup queue full")
		}
		ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
		defer cancel()
		conn, err := pool.Acquire(ctx)
		if err != nil {
			return book{}, 0, err
		}
		defer conn.Release()
		start := time.Now()
		var b book
		err = conn.QueryRow(ctx, lookupSQL, id).Scan(&b.ID, &b.Title, &b.Year)
		return b, time.Since(start), err
	}
}

func sendBook(w http.ResponseWriter, b book) {
	body, err := json.Marshal(b)
	if err != nil {
		w.WriteHeader(500)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(body)
}

func app(lookup lookupFunc, webRoot string) (http.Handler, error) {
	routes := http.NewServeMux()
	routes.HandleFunc("GET /bench/ping", func(w http.ResponseWriter, r *http.Request) {
		sendBook(w, book{42, "Dune", 1965})
	})
	routes.HandleFunc("GET /bench/books/{id}", func(w http.ResponseWriter, r *http.Request) {
		raw := r.PathValue("id")
		if len(raw) == 0 || len(raw) > 5 || raw[0] < '1' || raw[0] > '9' {
			w.WriteHeader(400)
			return
		}
		id, err := strconv.ParseUint(raw, 10, 32)
		if err != nil {
			w.WriteHeader(400)
			return
		}
		b, took, err := lookup(r.Context(), int32(id))
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			w.WriteHeader(503)
			return
		}
		w.Header().Set("Server-Timing", fmt.Sprintf("db;dur=%.3f", float64(took)/float64(time.Millisecond)))
		if err != nil {
			w.WriteHeader(404)
			return
		}
		sendBook(w, b)
	})
	if webRoot != "" {
		for _, file := range []string{"index.html", "style.css"} {
			data, err := os.ReadFile(filepath.Join(webRoot, file))
			if err != nil {
				return nil, err
			}
			mime := "text/html; charset=utf-8"
			if strings.HasSuffix(file, ".css") {
				mime = "text/css; charset=utf-8"
			}
			serve := func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", mime)
				w.Write(data)
			}
			routes.HandleFunc("GET /"+file, serve)
			if file == "index.html" {
				routes.HandleFunc("GET /{$}", serve)
			}
		}
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		responseHeaders(w.Header())
		if r.ContentLength != 0 {
			w.WriteHeader(413)
			return
		}
		routes.ServeHTTP(w, r)
	}), nil
}

func responseHeaders(h http.Header) {
	h.Set("Cache-Control", "no-store")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Content-Security-Policy", "default-src 'self'; base-uri 'none'; object-src 'none'; form-action 'self'; frame-ancestors 'none'")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("Cross-Origin-Resource-Policy", "same-origin")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
}

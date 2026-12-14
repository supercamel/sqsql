package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/time/rate"
)

func main() {
	port := flag.Int("port", 18081, "loopback app port, also used by the proxy to reach the app")
	webRoot := flag.String("www", "", "optional directory with index.html and style.css")
	domain := flag.String("proxy-host", "", "run the benchmark HTTPS proxy for this host instead of the app")
	certDir := flag.String("tls-dir", "", "proxy certificate directory containing fullchain.pem and privkey.pem")
	flag.Parse()
	if *port < 1 || *port > 65535 || flag.NArg() != 0 {
		log.Fatal("expected a valid port and no positional arguments")
	}
	addr := fmt.Sprintf("127.0.0.1:%d", *port)
	if *domain != "" {
		if *certDir == "" {
			log.Fatal("-tls-dir is required with -proxy-host")
		}
		log.Fatal(serveProxy(*domain, *certDir, addr))
	}
	cfg, err := poolConfig()
	if err != nil {
		log.Fatal(err)
	}
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		log.Fatal(err)
	}
	handler, err := app(newLookup(pool), *webRoot)
	if err != nil {
		log.Fatal(err)
	}
	log.Fatal(server(addr, handler).ListenAndServe())
}

type requestCountKey struct{}

func server(addr string, next http.Handler) *http.Server {
	limiter := rate.NewLimiter(3000, 3200)
	return &http.Server{
		Addr: addr, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second,
		WriteTimeout: 30 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384,
		HTTP2: &http.HTTP2Config{MaxConcurrentStreams: 8},
		ConnContext: func(ctx context.Context, _ net.Conn) context.Context {
			return context.WithValue(ctx, requestCountKey{}, new(atomic.Uint32))
		},
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			// Squeeze closes HTTP/1 connections after the hundredth request.
			if r.ProtoMajor == 1 && r.Context().Value(requestCountKey{}).(*atomic.Uint32).Add(1) >= 100 {
				w.Header().Set("Connection", "close")
			}
			if !limiter.Allow() {
				w.WriteHeader(429)
				return
			}
			next.ServeHTTP(w, r)
		}),
	}
}

// The temporary comparison proxy has one fixed loopback origin.
func proxyHandler(domain, addr string) http.Handler {
	target := &url.URL{Scheme: "http", Host: addr}
	proxy := &httputil.ReverseProxy{
		Rewrite: func(p *httputil.ProxyRequest) {
			p.SetURL(target)
			p.SetXForwarded()
			p.Out.Header.Set("X-Forwarded-Port", "443")
			p.Out.Header.Del("Cookie")
		},
		Transport: &http.Transport{MaxIdleConns: 8, MaxIdleConnsPerHost: 8,
			IdleConnTimeout: 5 * time.Second, ResponseHeaderTimeout: 27 * time.Second, DisableCompression: true},
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.EqualFold(r.Host, domain) && !strings.EqualFold(r.Host, domain+":443") {
			w.WriteHeader(421)
			return
		}
		if r.Method != "GET" && r.Method != "HEAD" {
			w.WriteHeader(405)
			return
		}
		if r.ContentLength != 0 {
			w.WriteHeader(413)
			return
		}
		proxy.ServeHTTP(w, r)
	})
}

func serveProxy(domain, certDir, addr string) error {
	redirect := server("0.0.0.0:80", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		responseHeaders(w.Header())
		if !strings.EqualFold(r.Host, domain) && !strings.EqualFold(r.Host, domain+":80") {
			w.WriteHeader(421)
			return
		}
		w.Header().Set("Location", "https://"+domain+r.URL.RequestURI())
		w.WriteHeader(http.StatusPermanentRedirect)
	}))
	go func() { log.Fatal(redirect.ListenAndServe()) }()
	https := server("0.0.0.0:443", proxyHandler(domain, addr))
	return https.ListenAndServeTLS(filepath.Join(certDir, "fullchain.pem"), filepath.Join(certDir, "privkey.pem"))
}

package main

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"e2ee-chat/internal/room"
	"e2ee-chat/internal/server"
)

var (
	gitCommit = "dev"
	buildTime = "unknown"
)

func parseListenAddr(raw string) (host string, port int, loopback bool, err error) {
	h, pStr, err := net.SplitHostPort(raw)
	if err != nil {
		return "", 0, false, fmt.Errorf("invalid ADDR format: %w", err)
	}
	p, err := strconv.Atoi(pStr)
	if err != nil || p < 1 || p > 65535 {
		return "", 0, false, fmt.Errorf("invalid port number")
	}
	if h == "localhost" {
		return "localhost", p, true, nil
	}
	ip := net.ParseIP(h)
	if ip == nil {
		return "", 0, false, fmt.Errorf("ADDR host must be an IP address or localhost")
	}
	return ip.String(), p, ip.IsLoopback(), nil
}

func resolveRawAddr() string {
	if addr := strings.TrimSpace(os.Getenv("ADDR")); addr != "" {
		return addr
	}
	if port := strings.TrimSpace(os.Getenv("PORT")); port != "" {
		return "0.0.0.0:" + port
	}
	return "127.0.0.1:8080"
}

func main() {
	host, port, isLoopback, err := parseListenAddr(resolveRawAddr())
	if err != nil {
		log.Fatal(err)
	}
	safeAddr := net.JoinHostPort(host, strconv.Itoa(port))

	webDir := os.Getenv("WEB_DIR")
	if webDir == "" {
		webDir = "./web"
	}

	certFile := os.Getenv("TLS_CERT_FILE")
	keyFile := os.Getenv("TLS_KEY_FILE")
	useTLS := certFile != "" || keyFile != ""
	trustProxyTLS := strings.EqualFold(os.Getenv("TRUST_PROXY_TLS"), "true")

	if useTLS && (certFile == "" || keyFile == "") {
		log.Fatal("both TLS_CERT_FILE and TLS_KEY_FILE must be set to enable TLS")
	}
	if !useTLS && !isLoopback && !trustProxyTLS {
		log.Fatal("refusing to bind plaintext HTTP on non-loopback address without TLS or TRUST_PROXY_TLS=true")
	}

	srv := server.NewWithBuildInfo(room.NewManager(), webDir, server.BuildInfo{
		Version:   "1.0.1",
		Commit:    gitCommit,
		BuildTime: buildTime,
	})

	httpSrv := &http.Server{
		Addr:              safeAddr,
		Handler:           srv.Router(),
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = httpSrv.Shutdown(shutdownCtx)
	}()

	if useTLS {
		httpSrv.TLSConfig = &tls.Config{MinVersion: tls.VersionTLS12}
		log.Printf("listening with TLS on port %d", port) // #nosec G706 -- FP-1: port is an int validated in 1..65535; CR/LF injection impossible
		err = httpSrv.ListenAndServeTLS(certFile, keyFile)
	} else {
		log.Printf("listening on port %d (local/proxy mode)", port) // #nosec G706 -- FP-1: port is an int validated in 1..65535; CR/LF injection impossible
		err = httpSrv.ListenAndServe()
	}

	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}

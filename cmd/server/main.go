package main

import (
	"crypto/tls"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"time"

	"e2ee-chat/internal/room"
	"e2ee-chat/internal/server"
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

func main() {
	rawAddr := os.Getenv("ADDR")
	if rawAddr == "" {
		rawAddr = "127.0.0.1:8080"
	}
	host, port, isLoopback, err := parseListenAddr(rawAddr)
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
	if useTLS && (certFile == "" || keyFile == "") {
		log.Fatal("both TLS_CERT_FILE and TLS_KEY_FILE must be set to enable TLS")
	}
	if !useTLS && !isLoopback {
		log.Fatal("refusing to bind plaintext HTTP on non-loopback address without TLS")
	}

	srv := server.New(room.NewManager(), webDir)
	httpSrv := &http.Server{
		Addr:              safeAddr,
		Handler:           srv.Router(),
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}

	if useTLS {
		httpSrv.TLSConfig = &tls.Config{MinVersion: tls.VersionTLS12}
		log.Printf("listening with TLS on port %d", port) // #nosec G706 -- FP-1: port is an int validated in 1..65535; CR/LF injection impossible
		if err := httpSrv.ListenAndServeTLS(certFile, keyFile); err != nil {
			log.Fatal(err)
		}
		return
	}

	log.Printf("listening on loopback port %d (local test mode)", port) // #nosec G706 -- FP-1: port is an int validated in 1..65535; CR/LF injection impossible
	if err := httpSrv.ListenAndServe(); err != nil {
		log.Fatal(err)
	}
}

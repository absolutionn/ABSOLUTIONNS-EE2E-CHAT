package server

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"e2ee-chat/internal/room"
)

func TestSecurityHeadersPresent(t *testing.T) {
	mgr := room.NewManager()
	ts := httptest.NewServer(New(mgr, "../../web").Router())
	defer ts.Close()

	paths := []string{"/", "/health", "/crypto.js", "/styles.css"}
	for _, path := range paths {
		resp, err := http.Get(ts.URL + path)
		if err != nil {
			t.Fatalf("GET %s failed: %v", path, err)
		}
		resp.Body.Close()

		if got := resp.Header.Get("X-Content-Type-Options"); got != "nosniff" {
			t.Errorf("%s: X-Content-Type-Options = %q, want nosniff", path, got)
		}
		if got := resp.Header.Get("X-Frame-Options"); got != "DENY" {
			t.Errorf("%s: X-Frame-Options = %q, want DENY", path, got)
		}
		if got := resp.Header.Get("Referrer-Policy"); got != "no-referrer" {
			t.Errorf("%s: Referrer-Policy = %q, want no-referrer", path, got)
		}
		csp := resp.Header.Get("Content-Security-Policy")
		if !strings.Contains(csp, "default-src 'self'") || !strings.Contains(csp, "frame-ancestors 'none'") {
			t.Errorf("%s: unexpected CSP = %q", path, csp)
		}
	}
}

func TestMethodNotAllowedOnRooms(t *testing.T) {
	mgr := room.NewManager()
	ts := httptest.NewServer(New(mgr, "../../web").Router())
	defer ts.Close()

	resp, err := http.Get(ts.URL + "/api/rooms")
	if err != nil {
		t.Fatalf("GET /api/rooms failed: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMethodNotAllowed {
		t.Fatalf("got status %d, want 405", resp.StatusCode)
	}
	if got := resp.Header.Get("Allow"); got != http.MethodPost {
		t.Fatalf("Allow header = %q, want POST", got)
	}
}

func TestCrossOriginWebSocketRejected(t *testing.T) {
	mgr := room.NewManager()
	ts := httptest.NewServer(New(mgr, "../../web").Router())
	defer ts.Close()

	roomID, err := mgr.CreateRoom()
	if err != nil {
		t.Fatalf("CreateRoom failed: %v", err)
	}

	req, err := http.NewRequest(http.MethodGet, ts.URL+"/ws?room="+roomID, nil)
	if err != nil {
		t.Fatalf("NewRequest failed: %v", err)
	}
	req.Header.Set("Connection", "Upgrade")
	req.Header.Set("Upgrade", "websocket")
	req.Header.Set("Sec-WebSocket-Version", "13")
	req.Header.Set("Sec-WebSocket-Key", "dGhlIHNhbXBsZSBub25jZQ==")
	req.Header.Set("Origin", "https://evil.example")

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("forged WS request failed: %v", err)
	}
	resp.Body.Close()

	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("forged cross-origin WS status = %d, want 403", resp.StatusCode)
	}
	if mgr.ActiveRooms() != 1 {
		t.Fatalf("ActiveRooms = %d after rejected cross-origin probe, want 1 (room preserved)", mgr.ActiveRooms())
	}
}

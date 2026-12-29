package main

import (
	"crypto/tls"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type side struct {
	in, out chan string
	p       peer
	dir     string
	cert    tls.Certificate
	key     string
}

func (s *side) read(t *testing.T, kind string) []string {
	t.Helper()
	select {
	case l := <-s.out:
		a := strings.Fields(l)
		if a[0] != kind {
			t.Fatalf("%s wanted %s", l, kind)
		}
		return a
	case <-time.After(8 * time.Second):
		t.Fatalf("timeout %s", kind)
	}
	return nil
}
func pair(t *testing.T) (*side, *side) {
	newSide := func() *side {
		d := t.TempDir()
		crt, e := identity(d)
		if e != nil {
			t.Fatal(e)
		}
		return &side{make(chan string, 20), make(chan string, 20), peer{}, d, crt, ""}
	}
	a, b := newSide(), newSide()
	l, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	defer l.Close()
	serve := func(s *side, c net.Conn, lead bool) {
		tc, id, e := secure(c, s.cert, lead, "")
		if e != nil {
			t.Error(e)
			return
		}
		s.p = peer{tc, id, lead}
		platform := "darwin"
		if lead {
			platform = "windows"
		}
		s.p.session(s.dir, platform, false, s.in, func(msg string) { s.out <- msg })
	}
	go func() {
		c, e := l.Accept()
		if e == nil {
			serve(b, c, false)
		}
	}()
	c, e := net.Dial("tcp4", l.Addr().String())
	if e != nil {
		t.Fatal(e)
	}
	go serve(a, c, true)
	first, second := a.read(t, "code"), b.read(t, "code")
	if first[2] != "darwin" || second[2] != "windows" {
		t.Fatal("unexpected peer platforms")
	}
	x, y := first[1], second[1]
	if x != y {
		t.Fatal("comparison mismatch")
	}
	a.in <- "accept " + x
	b.in <- "accept " + y
	a.key = a.read(t, "online")[2]
	b.key = b.read(t, "online")[2]
	if pin, e := os.ReadFile(filepath.Join(a.dir, "peer")); e != nil || string(pin) != ownID(b.cert) {
		t.Fatal("pin")
	}
	t.Cleanup(func() { a.p.c.Close(); b.p.c.Close() })
	return a, b
}
func TestSwitch(t *testing.T) {
	a, b := pair(t)
	for _, s := range []*side{a, b} {
		s.in <- "take " + s.key
		var id string
		for _, cmd := range stages {
			x, y := a.read(t, cmd), b.read(t, cmd)
			if x[1] != y[1] || x[2] == y[2] || (x[2] == "target") != (s == a) {
				t.Fatal("roles")
			}
			id = x[1]
			a.in <- "ok " + id + " " + cmd
			b.in <- "ok " + id + " " + cmd
		}
		a.read(t, "commit")
		b.read(t, "commit")
	}
}
func TestLostPeer(t *testing.T) {
	a, b := pair(t)
	a.in <- "take " + a.key
	b.in <- "take " + b.key
	x, y := a.read(t, "prepare"), b.read(t, "prepare")
	if x[2] == y[2] {
		t.Fatal("split brain")
	}
	a.in <- "ok " + x[1] + " prepare"
	b.in <- "ok " + y[1] + " prepare"
	a.read(t, "release")
	b.read(t, "release")
	b.p.c.Close()
	a.read(t, "abort")
	b.read(t, "abort")
}
func TestReject(t *testing.T) {
	a, b := pair(t)
	b.in <- "give " + b.key
	x := a.read(t, "prepare")
	b.read(t, "prepare")
	a.in <- "fail " + x[1]
	a.read(t, "abort")
	b.read(t, "abort")
}

func TestStaleAndUnconfirmed(t *testing.T) {
	a, b := pair(t)
	a.in <- "give lastsession"
	b.in <- "give " + b.key
	for _, stage := range stages {
		x, y := a.read(t, stage), b.read(t, stage)
		if x[2] != "target" || y[2] != "source" {
			t.Fatal("stale command")
		}
		if stage == "verify" {
			a.in <- "fail " + x[1]
			a.read(t, "abort")
			b.read(t, "abort")
			return
		}
		a.in <- "ok " + x[1] + " " + stage
		b.in <- "ok " + y[1] + " " + stage
	}
}

func TestWrongPin(t *testing.T) {
	a, b := pair(t)
	x, y := net.Pipe()
	defer x.Close()
	defer y.Close()
	go func() { defer y.Close(); secure(y, b.cert, false, ownID(a.cert)) }()
	if _, _, e := secure(x, a.cert, true, strings.Repeat("0", 64)); e == nil {
		t.Fatal("accepted wrong peer")
	}
}

func TestNoPictureTimeout(t *testing.T) {
	a, b := pair(t)
	a.in <- "take " + a.key
	for _, stage := range stages {
		x, y := a.read(t, stage), b.read(t, stage)
		if stage != "verify" {
			a.in <- "ok " + x[1] + " " + stage
		}
		b.in <- "ok " + y[1] + " " + stage
	}
	// Neither end should commit just because the target OS reports an output.
	select {
	case line := <-a.out:
		if !strings.HasPrefix(line, "abort ") {
			t.Fatalf("unexpected result %s", line)
		}
	case <-time.After(23 * time.Second):
		t.Fatal("did not abort")
	}
	b.read(t, "abort")
}

func TestPreflight(t *testing.T) {
	a, b := pair(t)
	if a.p.c.ConnectionState().NegotiatedProtocol != statusVersion {
		t.Fatal("no status negotiation")
	}
	a.in <- "status stale ready"
	a.in <- "status " + a.key + " unknown"
	for _, s := range []string{"bind", "extend", "locked", "busy", "disabled", "ready"} {
		a.in <- "status " + a.key + " " + s
		got := b.read(t, "status")
		if got[1] != b.key || got[2] != s {
			t.Fatal(got)
		}
	}
	b.in <- "take " + b.key
	for _, phase := range stages {
		x, y := a.read(t, phase), b.read(t, phase)
		b.in <- "status " + b.key + " busy"
		if got := a.read(t, "status"); got[2] != "busy" || got[1] != a.key {
			t.Fatal(got)
		}
		a.in <- "ok " + x[1] + " " + phase
		b.in <- "ok " + y[1] + " " + phase
	}
	a.read(t, "commit")
	b.read(t, "commit")
}

// A v1-only peer must never receive a new message, even if the new GUI
// keeps publishing local readiness. Exercise both TLS directions.
func TestLegacyPreflight(t *testing.T) {
	for _, dial := range []bool{false, true} {
		crt, _ := identity(t.TempDir())
		old, _ := identity(t.TempDir())
		l, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer l.Close()
		ch := make(chan *tls.Conn, 1)
		go func() {
			conn, e := l.Accept()
			if e != nil {
				ch <- nil
				return
			}
			cfg := &tls.Config{Certificates: []tls.Certificate{old}, NextProtos: []string{version}, ClientAuth: tls.RequireAnyClientCert, InsecureSkipVerify: true}
			tc := tls.Server(conn, cfg)
			if !dial {
				tc = tls.Client(conn, cfg)
			}
			if tc.Handshake() != nil {
				ch <- nil
				return
			}
			ch <- tc
		}()
		c, e := net.Dial("tcp4", l.Addr().String())
		if e != nil {
			t.Fatal(e)
		}
		tc, id, e := secure(c, crt, dial, ownID(old))
		if e != nil {
			t.Fatal(e)
		}
		prev := <-ch
		if prev == nil || tc.ConnectionState().NegotiatedProtocol != version {
			t.Fatal("no legacy fallback")
		}
		defer prev.Close()
		defer tc.Close()
		in, remote, out := make(chan string, 2), make(chan string), make(chan string, 2)
		p := peer{tc, id, false}
		go p.run(in, remote, func(msg string) { out <- msg }, "s")
		if got := <-out; got != "status s legacy" {
			t.Fatal(got)
		}
		in <- "status s ready"
		in <- "take s"
		prev.SetReadDeadline(time.Now().Add(3 * time.Second))
		var buf [128]byte
		n, err := prev.Read(buf[:])
		close(in)
		if err != nil || string(buf[:n]) != "take\n" {
			t.Fatal("unexpected legacy message", string(buf[:n]), err)
		}
	}
}

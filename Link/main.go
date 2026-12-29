// DeskPilot Link. The native client owns all display APIs. stdin/stdout are
// private pipes, never a TCP command shell. One process serves one pairing.
package main

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"fmt"
	"io"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/grandcat/zeroconf"
)

const service = "_deskpilot._tcp"
const version = "deskpilot/1"
const statusVersion = "deskpilot/2"

func fingerprint(b []byte) string { return fmt.Sprintf("%x", sha256.Sum256(b)) }
func identity(dir string) (tls.Certificate, error) {
	path := filepath.Join(dir, "identity")
	b, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		_, key, e := ed25519.GenerateKey(rand.Reader)
		if e != nil {
			return tls.Certificate{}, e
		}
		b = key.Seed()
		if err = os.WriteFile(path, b, 0600); err != nil {
			return tls.Certificate{}, err
		}
	} else if err != nil {
		return tls.Certificate{}, err
	}
	if len(b) != ed25519.SeedSize {
		return tls.Certificate{}, fmt.Errorf("bad identity")
	}
	key := ed25519.NewKeyFromSeed(b)
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().AddDate(1, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, key.Public(), key)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, err
}
func ownID(cert tls.Certificate) string {
	c, _ := x509.ParseCertificate(cert.Certificate[0])
	return fingerprint(c.RawSubjectPublicKeyInfo)
}
func secure(conn net.Conn, cert tls.Certificate, dial bool, expected string) (*tls.Conn, string, error) {
	// There is no public CA for these local identities. Pin the peer SPKI
	// independently on BOTH roles. An unpinned connection is pairing-only.
	id := ""
	config := &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13, NextProtos: []string{statusVersion, version}, ClientAuth: tls.RequireAnyClientCert, InsecureSkipVerify: true,
		VerifyConnection: func(s tls.ConnectionState) error {
			if len(s.PeerCertificates) != 1 || (s.NegotiatedProtocol != version && s.NegotiatedProtocol != statusVersion) {
				return fmt.Errorf("protocol")
			}
			id = fingerprint(s.PeerCertificates[0].RawSubjectPublicKeyInfo)
			if (expected != "" && id != expected) || id == ownID(cert) {
				return fmt.Errorf("identity")
			}
			return nil
		}}
	conn.SetDeadline(time.Now().Add(4 * time.Second))
	var c *tls.Conn
	if dial {
		c = tls.Client(conn, config)
	} else {
		c = tls.Server(conn, config)
	}
	err := c.Handshake()
	return c, id, err
}
func lines(r io.Reader, out chan<- string, done <-chan struct{}) {
	defer close(out)
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 256), 256)
	for sc.Scan() {
		select {
		case out <- sc.Text():
		case <-done:
			return
		}
	}
}

type peer struct {
	c    *tls.Conn
	id   string
	lead bool
}

func local(ip net.IP) bool { return ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLoopback() }
func find(ctx context.Context, ln net.Listener, cert tls.Certificate, pin string, found chan<- peer) {
	me := ownID(cert)
	work := make(chan struct{}, 4)
	hello := func(c net.Conn, dial bool, want string) {
		defer func() { <-work }()
		tc, id, err := secure(c, cert, dial, want)
		if err != nil || dial != (me < id) {
			c.Close()
			return
		}
		select {
		case found <- peer{tc, id, dial}:
		case <-ctx.Done():
			c.Close()
		case <-time.After(time.Second):
			c.Close()
		}
	}
	go func() {
		for {
			c, e := ln.Accept()
			if e != nil {
				return
			}
			if !local(c.RemoteAddr().(*net.TCPAddr).IP) {
				c.Close()
				continue
			}
			select {
			case work <- struct{}{}:
				go hello(c, false, pin)
			default:
				c.Close()
			}
		}
	}()
	for ctx.Err() == nil {
		cycle, cancel := context.WithTimeout(ctx, 6*time.Second)
		entries := make(chan *zeroconf.ServiceEntry, 8)
		resolver, e := zeroconf.NewResolver(zeroconf.SelectIPTraffic(zeroconf.IPv4))
		if e != nil || resolver.Browse(cycle, service, "local.", entries) != nil {
			cancel()
			time.Sleep(time.Second)
			continue
		}
	search:
		for {
			select {
			case <-cycle.Done():
				break search
			case entry, ok := <-entries:
				if !ok {
					break search
				}
				if len(entry.Text) < 1 || entry.Port < 1 || entry.Port > 65535 {
					continue
				}
				id := strings.TrimPrefix(entry.Text[0], "id=")
				if _, e := hex.DecodeString(id); e != nil || len(id) != 64 || id <= me || (pin != "" && id != pin) {
					continue
				}
				for _, ip := range entry.AddrIPv4 {
					if !local(ip) {
						continue
					}
					select {
					case work <- struct{}{}:
						go func(addr, want string) {
							c, e := net.DialTimeout("tcp4", addr, 2*time.Second)
							if e != nil {
								<-work
								return
							}
							hello(c, true, want)
						}(net.JoinHostPort(ip.String(), fmt.Sprint(entry.Port)), id)
					default:
					}
				}
			}
		}
		cancel()
	}
}

func connect(dir, pin string, cert tls.Certificate) (peer, error) {
	ln, err := net.Listen("tcp4", ":0")
	if err != nil {
		return peer{}, err
	}
	defer ln.Close()
	id := ownID(cert)
	instance, port := "DeskPilot-"+id[:12], ln.Addr().(*net.TCPAddr).Port
	ad, err := zeroconf.Register(instance, service, "local.", port, []string{"id=" + id}, nil)
	if err != nil {
		return peer{}, err
	}
	defer ad.Shutdown()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	ch := make(chan peer)
	go find(ctx, ln, cert, pin, ch)
	if runtime.GOOS == "windows" {
		if host, err := os.Hostname(); err == nil {
			go announceWindows(ctx, instance, host, id, port)
		}
	}
	select {
	case p := <-ch:
		return p, nil
	case <-ctx.Done():
		return peer{}, ctx.Err()
	}
}
func (p peer) send(line string) bool {
	p.c.SetWriteDeadline(time.Now().Add(2 * time.Second))
	_, e := fmt.Fprintln(p.c, line)
	return e == nil
}

func (p peer) session(dir, platform string, paired bool, input <-chan string, emit func(string)) {
	done := make(chan struct{})
	defer close(done)
	defer p.c.Close()
	p.c.SetReadDeadline(time.Time{})
	remote := make(chan string, 8)
	go lines(p.c, remote, done)
	mode := "pair"
	if paired {
		mode = "pinned"
	}
	if !p.send("hello " + platform + " " + mode) {
		return
	}
	var osName string
	select {
	case hello := <-remote:
		f := strings.Fields(hello)
		if len(f) != 3 || f[0] != "hello" || f[2] != mode || (f[1] != "windows" && f[1] != "darwin") {
			return
		}
		osName = f[1]
	case <-time.After(4 * time.Second):
		return
	}
	if !paired {
		s := p.c.ConnectionState()
		key, e := s.ExportKeyingMaterial("EXPORTER-DeskPilot-confirm-v1", nil, 5)
		if e != nil {
			return
		}
		code := strings.ToUpper(hex.EncodeToString(key))
		emit("code " + code + " " + osName)
		timer := time.NewTimer(75 * time.Second)
		defer timer.Stop()
		localOK, remoteOK := false, false
		for !localOK || !remoteOK {
			select {
			case <-timer.C:
				return
			case text, ok := <-input:
				if !ok {
					return
				}
				if !localOK && text == "accept "+code {
					localOK = p.send("accept")
					if !localOK {
						return
					}
				}
			case text, ok := <-remote:
				if !ok || text != "accept" {
					return
				}
				remoteOK = true
			}
		}
		if os.WriteFile(filepath.Join(dir, "peer"), []byte(p.id), 0600) != nil {
			return
		}
	}
	if !p.send("ready") {
		return
	}
	select {
	case msg := <-remote:
		if msg != "ready" {
			return
		}
	case <-time.After(5 * time.Second):
		return
	}
	var nonce [12]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		return
	}
	key := hex.EncodeToString(nonce[:])
	emit("online " + osName + " " + key)
	defer emit("offline")
	p.run(input, remote, emit, key)
}
func main() {
	if len(os.Args) < 2 {
		return
	}
	dir := os.Args[1]
	if os.MkdirAll(dir, 0700) != nil {
		return
	}
	cert, e := identity(dir)
	if e != nil {
		return
	}
	input := make(chan string, 8)
	go func() { lines(os.Stdin, input, nil); os.Exit(0) }()
	until := time.Now().Add(100 * time.Second)
	for {
		pin, err := os.ReadFile(filepath.Join(dir, "peer"))
		if err != nil && !os.IsNotExist(err) {
			return
		}
		if err == nil && len(pin) != 64 {
			return
		}
		if len(pin) == 0 && (len(os.Args) != 3 || os.Args[2] != "pair" || time.Now().After(until)) {
			fmt.Println("unpaired")
			return
		}
		if len(pin) > 0 {
			fmt.Println("offline")
		} else {
			fmt.Println("searching")
		}
		p, err := connect(dir, string(pin), cert)
		if err == nil {
			p.session(dir, runtime.GOOS, len(pin) > 0, input, func(line string) { fmt.Println(line) })
		}
		time.Sleep(2 * time.Second)
	}
}

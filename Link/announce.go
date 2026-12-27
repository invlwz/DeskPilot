package main

import (
	"context"
	"net"
	"strings"
	"time"

	"github.com/miekg/dns"
	"golang.org/x/net/ipv4"
)

// Windows may ignore the per-packet interface index used by zeroconf when
// several adapters are active. Also announce on explicitly selected IPv4
// interfaces during discovery only. The existing resolver and pairing flow are unchanged.
func announceWindows(ctx context.Context, instance, hostname, id string, port int) {
	adapters, err := net.Interfaces()
	if err != nil {
		return
	}
	host := strings.TrimSuffix(hostname, ".")
	if !strings.HasSuffix(host, ".local") {
		host += ".local"
	}
	for _, adapter := range adapters {
		if adapter.Flags&(net.FlagUp|net.FlagMulticast) != net.FlagUp|net.FlagMulticast {
			continue
		}
		addresses, err := adapter.Addrs()
		if err != nil {
			continue
		}
		for _, address := range addresses {
			n, ok := address.(*net.IPNet)
			if !ok || n.IP.To4() == nil || !local(n.IP) || n.IP.IsLoopback() {
				continue
			}
			go announceOn(ctx, adapter, announcement(instance, host+".", id, port, n.IP.To4()))
			break
		}
	}
}

func announcement(instance, host, id string, port int, ip net.IP) []byte {
	kind := service + ".local."
	name := instance + "." + kind
	header := func(owner string, t uint16) dns.RR_Header {
		return dns.RR_Header{Name: owner, Rrtype: t, Class: dns.ClassINET, Ttl: 6}
	}
	message := dns.Msg{MsgHdr: dns.MsgHdr{Response: true, Authoritative: true}}
	message.Answer = []dns.RR{
		&dns.PTR{Hdr: header(kind, dns.TypePTR), Ptr: name},
		&dns.SRV{Hdr: header(name, dns.TypeSRV), Port: uint16(port), Target: host},
		&dns.TXT{Hdr: header(name, dns.TypeTXT), Txt: []string{"id=" + id}},
		&dns.A{Hdr: header(host, dns.TypeA), A: ip},
	}
	buf, err := message.Pack()
	if err != nil {
		return nil
	}
	return buf
}

func announceOn(ctx context.Context, adapter net.Interface, data []byte) {
	if len(data) == 0 {
		return
	}
	group := &net.UDPAddr{IP: net.IPv4(224, 0, 0, 251), Port: 5353}
	conn, err := net.ListenMulticastUDP("udp4", &adapter, group)
	if err != nil {
		return
	}
	defer conn.Close()
	p := ipv4.NewPacketConn(conn)
	if p.SetMulticastInterface(&adapter) != nil || p.SetMulticastTTL(255) != nil || p.SetMulticastLoopback(true) != nil {
		return
	}
	timer := time.NewTimer(300 * time.Millisecond)
	defer timer.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-timer.C:
			if _, err := p.WriteTo(data, nil, group); err != nil {
				return
			}
			timer.Reset(3 * time.Second)
		}
	}
}

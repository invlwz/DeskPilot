package main

import (
	"github.com/miekg/dns"
	"net"
	"testing"
)

func TestWindowsAnnouncement(t *testing.T) {
	ip := net.IPv4(192, 0, 2, 1).To4()
	const instance = "DeskPilot-fixture"
	const host = "deskpilot-test.local."
	var msg dns.Msg
	if err := msg.Unpack(announcement(instance, host, "fixture", 31000, ip)); err != nil {
		t.Fatal(err)
	}
	if !msg.Response || !msg.Authoritative || len(msg.Answer) != 4 {
		t.Fatal("bad service response")
	}
	ptr := msg.Answer[0].(*dns.PTR)
	srv := msg.Answer[1].(*dns.SRV)
	txt := msg.Answer[2].(*dns.TXT)
	addr := msg.Answer[3].(*dns.A)
	if ptr.Hdr.Name != service+".local." || ptr.Ptr != instance+"."+service+".local." ||
		srv.Hdr.Name != ptr.Ptr || srv.Target != host || srv.Port != 31000 ||
		txt.Hdr.Name != ptr.Ptr || len(txt.Txt) != 1 || txt.Txt[0] != "id=fixture" ||
		addr.Hdr.Name != host || !ip.Equal(addr.A) {
		t.Fatal("inconsistent discovery records")
	}
}

package main

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"strings"
	"time"
)

// The lower fingerprint serializes requests. Both participants advance
// independently only after both native clients have acknowledged the stage.
// Only fixed readiness codes are shared. They report prerequisites and
// never advance a transaction or authorize a change to display output.
func validState(s string) bool {
	switch s {
	case "ready", "bind", "extend", "locked", "busy", "disabled":
		return true
	}
	return false
}

var stages = []string{"prepare", "release", "verify"}

func (p peer) run(input, remote <-chan string, emit func(string), key string) {
	supported := p.c.ConnectionState().NegotiatedProtocol == statusVersion
	if !supported {
		emit("status " + key + " legacy")
	}
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	last := time.Now()
	var deadline time.Time
	var tx string
	var mine, localOK, remoteOK bool
	var phase int
	role := func() string {
		if mine {
			return "target"
		}
		return "source"
	}
	defer func() {
		if tx != "" {
			emit("abort " + tx + " " + role())
		}
	}()
	advance := func() {
		localOK = false
		remoteOK = false
		deadline = time.Now().Add(18 * time.Second)
		emit(stages[phase] + " " + tx + " " + role())
	}
	start := func(id string, target bool) { tx = id; mine = target; phase = 0; advance() }
	request := func(target bool) bool {
		if tx != "" {
			return true
		}
		if !p.lead {
			if target {
				return p.send("take")
			}
			return p.send("give")
		}
		var id [12]byte
		if _, e := rand.Read(id[:]); e != nil {
			return false
		}
		s := hex.EncodeToString(id[:])
		if !p.send(fmt.Sprintf("start %s %t", s, !target)) {
			return false
		}
		start(s, target)
		return true
	}
	for {
		select {
		case <-tick.C:
			if time.Since(last) > 6*time.Second || !p.send("ping") {
				return
			}
			if tx != "" && time.Now().After(deadline) {
				return
			}
		case line, ok := <-input:
			if !ok {
				return
			}
			if strings.HasPrefix(line, "status ") {
				state, ok := strings.CutPrefix(line, "status "+key+" ")
				if supported && ok && validState(state) && !p.send("state "+state) {
					return
				}
				continue
			}
			if line == "take "+key || line == "give "+key {
				if !request(line == "take "+key) {
					return
				}
				continue
			}
			if tx == "" {
				continue
			}
			if line == "fail "+tx {
				return
			}
			if line == "ok "+tx+" "+stages[phase] && !localOK {
				if !p.send(line) {
					return
				}
				localOK = true
			}
		case line, ok := <-remote:
			if !ok {
				return
			}
			last = time.Now()
			if supported && strings.HasPrefix(line, "state ") {
				state := strings.TrimPrefix(line, "state ")
				if !validState(state) {
					return
				}
				emit("status " + key + " " + state)
				continue
			}
			if line == "ping" {
				continue
			}
			if (line == "give" || line == "take") && p.lead {
				if !request(line == "give") {
					return
				}
				continue
			}
			f := strings.Fields(line)
			if len(f) == 3 && f[0] == "start" && !p.lead && tx == "" {
				if _, e := hex.DecodeString(f[1]); e != nil || len(f[1]) != 24 || (f[2] != "true" && f[2] != "false") {
					return
				}
				start(f[1], f[2] == "true")
				continue
			}
			if tx == "" || line != "ok "+tx+" "+stages[phase] || remoteOK {
				return
			}
			remoteOK = true
		}
		if localOK && remoteOK {
			phase++
			if phase == len(stages) {
				emit("commit " + tx + " " + role())
				tx = ""
				localOK = false
				remoteOK = false
			} else {
				advance()
			}
		}
	}
}

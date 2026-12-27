"""Smoke test using a real LAN. No display API calls. Run on a trusted network."""
import subprocess, sys, tempfile, queue, threading, pathlib

class Node:
    def __init__(self, name, pair=False):
        self.q = queue.Queue()
        self.p = subprocess.Popen([sys.argv[1], str(pathlib.Path(tmp) / name)] +
                                  (["pair"] if pair else []),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        for line in self.p.stdout:
            self.q.put(line.split())

    def read(self, phase):
        while True:
            line = self.q.get(timeout=30)
            if line[0] == phase:
                return line
            assert line[0] in ["searching", "offline"], line[0]

    def send(self, line):
        print(line, file=self.p.stdin, flush=True)

    def close(self):
        self.p.stdin.close()
        self.p.wait(timeout=5)

with tempfile.TemporaryDirectory(dir="build") as tmp:
    for pair in (True, False):
        a, b = Node("a", pair), Node("b", pair)
        try:
            if pair:
                code = a.read("code")[1]
                assert code == b.read("code")[1]
                a.send("accept "+code)
                b.send("accept "+code)
            ka, kb = a.read("online")[2], b.read("online")[2]
            for node, key in [(a, ka), (b, kb)]:
                node.send("take "+key)
                for stage in ("prepare", "release", "verify", "commit"):
                    x, y = a.read(stage), b.read(stage)
                    assert x[1] == y[1] and x[2] != y[2] and (x[2]=="target") == (node is a)
                    if stage != "commit":
                        a.send("ok "+x[1]+" "+stage)
                        b.send("ok "+x[1]+" "+stage)
            print("PASS discovery, pairing" if pair else "PASS pinned reconnect", "and both directions")
        finally:
            a.close()
            b.close()

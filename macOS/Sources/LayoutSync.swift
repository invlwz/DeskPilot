import Foundation

extension Controller {
    var syncEnabled: Bool {
        options.oinkEnabled && !options.paused && !peer.active && plan?.layoutsReady == true && !physicalMode
    }

    func observeInput(_ signal: Signal) {
        guard syncEnabled else {return}
        if let pending = oinkPending,
           signal != .unknown, (signal == .here) != (pending == .mac) {
            oinkGeneration += 1
            oinkPending = nil
        }
        guard let target = evidence.accept(signal, threshold: options.threshold) else {return}
        // An impending display transition owns the timing. Wait until it passes verification.
        if role == .extended && target == .windows && !mustSeeMac {return}
        if role == .autoDisabled && target == .mac && options.resume {return}
        scheduleOink(target, delay: 0)
    }

    func scheduleOink(_ target: Workstation, delay: Double) {
        guard syncEnabled, !quitting, oinkPending != target, oinkDone != target else {return}
        guard let plan else {return}
        let name = target == .mac ? plan.mac:plan.pc
        oinkDone = nil
        oinkPending = target
        oinkGeneration += 1
        let ticket = oinkGeneration
        oinkStatus = "正在确认" + name
        func valid() -> Bool {
            guard ticket == self.oinkGeneration, self.syncEnabled, !self.busy, !self.quitting,
                  self.blocks.isEmpty, unlocked() else {return false}
            let t = Topology()
            if let r = self.rescue {return t.retained(r.ticket.layout.keep.key)}
            return t.extended
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            guard valid() else {
                if ticket == oinkGeneration {oinkPending=nil}
                return
            }
            let pair = Layout()
            let keep = rescue?.ticket.layout.keep.key
            oinkQueue.async { [self] in
                let result: Result<String, OinkError>
                do {
                    let text = try OinkClient().apply(.named(name)) { DispatchQueue.main.sync {valid()} }
                    result = .success(text)
                } catch {result = .failure(error as? OinkError ?? .unavailable)}
                DispatchQueue.main.async { [self] in
                    guard ticket == oinkGeneration else {return}
                    oinkPending = nil
                    switch result {
                    case .success(let message):
                        oinkDone = target
                        oinkStatus = name
                        record("Oink \(message) \(name)")
                        let verified = pair?.correct ?? keep.map { Topology().retained($0) } ?? false
                        if !verified {
                            oinkStatus = "请检查系统排列"
                            record("Oink 布局加载后系统排列有变化，保留现场设置")
                        }
                    case .failure(let error):
                        oinkStatus = error.rawValue
                        record("Oink \(name) \(error.rawValue)")
                        if error == .unavailable || error == .busy {
                            // Retry a read-only readiness check at most once every 30 s.
                            oinkDone = target
                            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                                guard let self, self.oinkGeneration == ticket else {return}
                                self.oinkDone = nil
                                self.evidence = InputEvidence()
                            }
                        } else if error != .stale {
                            oinkDone = target
                        }
                    }
                }
            }
        }
    }
}

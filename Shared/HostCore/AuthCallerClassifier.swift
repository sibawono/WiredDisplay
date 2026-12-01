import Darwin
import Foundation

/// Classifies the calling process of a `sudo` (PAM) or `ssh-agent` Unix socket request
/// by walking its parent PID chain (`LOCAL_PEERPID` -> `sysctl` -> `proc_pidpath`).
///
/// Used to enrich iPad Touch ID / Face ID prompts and structured audit logs so the user
/// sees whether a request came from a human terminal (`Terminal`, `iTerm2`, etc.) or an AI agent.
public enum AuthCaller: Equatable, Sendable {
    case aiAgent(name: String, leaf: String?)
    case terminal(name: String, leaf: String?)
    case app(name: String)
    case unknown

    public var auditLabel: String {
        switch self {
        case .aiAgent(let name, let leaf):
            if let leaf, !leaf.isEmpty, leaf.caseInsensitiveCompare(name) != .orderedSame {
                return "\(leaf) via \(name) [AI Agent]"
            }
            return "\(name) [AI Agent]"
        case .terminal(let name, let leaf):
            if let leaf, !leaf.isEmpty, leaf.caseInsensitiveCompare(name) != .orderedSame {
                return "\(leaf) via \(name)"
            }
            return name
        case .app(let name):
            return name
        case .unknown:
            return "unknown"
        }
    }
}

public enum AuthCallerClassifier {
    private static let agentMatchers: [(pattern: String, display: String)] = [
        ("Antigravity.app", "Antigravity"),
        ("/claude", "Claude"),
        ("/Claude.app", "Claude"),
        ("Cursor.app", "Cursor"),
        ("/cursor", "Cursor"),
        ("/codex", "Codex"),
        ("/gemini", "Gemini CLI"),
        ("Windsurf.app", "Windsurf"),
        ("/windsurf", "Windsurf"),
        ("/cline", "Cline"),
        ("/aider", "Aider"),
        ("/copilot", "Copilot CLI"),
        ("/opencode", "OpenCode"),
        ("Zed.app", "Zed"),
        ("/zed", "Zed"),
        ("/roo", "Roo"),
        ("/goose", "Goose"),
        ("Kiro.app", "Kiro"),
        ("Trae.app", "Trae"),
    ]

    private static let terminalMatchers: [(pattern: String, display: String)] = [
        ("Terminal.app", "Terminal"),
        ("iTerm.app", "iTerm2"),
        ("iTerm2", "iTerm2"),
        ("Warp.app", "Warp"),
        ("WarpPreview.app", "Warp"),
        ("Ghostty.app", "Ghostty"),
        ("/ghostty", "Ghostty"),
        ("Alacritty.app", "Alacritty"),
        ("/alacritty", "Alacritty"),
        ("kitty.app", "Kitty"),
        ("/kitty", "Kitty"),
        ("WezTerm.app", "WezTerm"),
        ("/wezterm", "WezTerm"),
        ("Hyper.app", "Hyper"),
        ("/tmux", "tmux"),
        ("/screen", "screen"),
    ]

    /// Pure classification over an ordered list of ancestor executable paths, starting at the peer process itself.
    public static func classify(ancestorPaths: [String]) -> AuthCaller {
        guard let firstPath = ancestorPaths.first, !firstPath.isEmpty else { return .unknown }
        let leafName = (firstPath as NSString).lastPathComponent
        let cleanLeaf = leafName.isEmpty ? nil : leafName

        for path in ancestorPaths {
            if let agent = agentMatchers.first(where: { path.contains($0.pattern) }) {
                return .aiAgent(name: agent.display, leaf: cleanLeaf)
            }
            if let term = terminalMatchers.first(where: { path.contains($0.pattern) }) {
                return .terminal(name: term.display, leaf: cleanLeaf)
            }
        }
        if let cleanLeaf {
            return .app(name: cleanLeaf)
        }
        return .unknown
    }

    /// Formats a bounded, human-readable prompt reason for the iPad Touch ID / Face ID sheet.
    public static func formatReason(service: String, username: String, caller: AuthCaller, maxLength: Int = 110) -> String {
        let label = caller.auditLabel
        let base: String
        if caller == .unknown {
            base = "Approve \(service) for \(username)"
        } else {
            base = "Approve \(service) (\(label)) for \(username)"
        }
        if base.count <= maxLength { return base }
        return String(base.prefix(max(1, maxLength - 1))) + "…"
    }

    /// Walks up to 12 parent processes starting from the Unix domain socket's `LOCAL_PEERPID`.
    public static func classify(socketFD: Int32) -> AuthCaller {
        guard let pid = peerPID(of: socketFD), pid > 0 else { return .unknown }
        return classify(fromPID: pid)
    }

    public static func classify(fromPID startPID: pid_t) -> AuthCaller {
        var paths: [String] = []
        var pid = startPID
        for _ in 0..<12 {
            guard let path = procPath(pid: pid) else { break }
            paths.append(path)
            guard let parent = parentPID(of: pid), parent > 1, parent != pid else { break }
            pid = parent
        }
        return classify(ancestorPaths: paths)
    }

    private static func peerPID(of socketFD: Int32) -> pid_t? {
        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(socketFD, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0 else { return nil }
        return pid
    }

    private static func procPath(pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard n > 0 else { return nil }
        return buf.withUnsafeBufferPointer { raw in
            let bytes = raw.prefix(Int(n)).map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var size = MemoryLayout<kinfo_proc>.stride
        let rc = mib.withUnsafeMutableBufferPointer { buf -> Int32 in
            sysctl(buf.baseAddress, UInt32(buf.count), &info, &size, nil, 0)
        }
        guard rc == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}

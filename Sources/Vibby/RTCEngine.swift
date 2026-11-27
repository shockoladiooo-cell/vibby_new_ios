import AVFoundation
import Foundation
#if canImport(WebRTC)
import WebRTC
#endif

struct IceServer {
    var urls: [String]
    var user: String?
    var credential: String?
}

enum RTCErr: Error { case unavailable, failed }

#if canImport(WebRTC)

/// Тонкая обёртка над WebRTC (аудио). Сигналинг и CallKit живут в CallManager.
final class RTCEngine: NSObject, RTCPeerConnectionDelegate {
    static let available = true

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    var onCandidate: ((String, String?, Int) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?
    var onFailed: (() -> Void)?

    private var pc: RTCPeerConnection?
    private var track: RTCAudioTrack?

    /// Звук включается только когда CallKit активирует аудиосессию.
    static func setup() {
        let s = RTCAudioSession.sharedInstance()
        s.useManualAudio = true
        s.isAudioEnabled = false
    }

    static func audioDidActivate(_ session: AVAudioSession) {
        let s = RTCAudioSession.sharedInstance()
        s.audioSessionDidActivate(session)
        s.isAudioEnabled = true
    }

    static func audioDidDeactivate(_ session: AVAudioSession) {
        let s = RTCAudioSession.sharedInstance()
        s.audioSessionDidDeactivate(session)
        s.isAudioEnabled = false
    }

    init(servers: [IceServer]) throws {
        super.init()
        let cfg = RTCConfiguration()
        cfg.iceServers = servers.map {
            if let u = $0.user, let c = $0.credential {
                return RTCIceServer(urlStrings: $0.urls, username: u, credential: c)
            }
            return RTCIceServer(urlStrings: $0.urls)
        }
        cfg.sdpSemantics = .unifiedPlan
        cfg.bundlePolicy = .maxBundle
        cfg.rtcpMuxPolicy = .require
        let cons = RTCMediaConstraints(mandatoryConstraints: nil,
                                       optionalConstraints: ["DtlsSrtpKeyAgreement": "true"])
        guard let p = Self.factory.peerConnection(with: cfg, constraints: cons, delegate: self) else {
            throw RTCErr.failed
        }
        pc = p
        let src = Self.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let t = Self.factory.audioTrack(with: src, trackId: "vibby-audio")
        track = t
        p.add(t, streamIds: ["vibby-stream"])
    }

    private var audioConstraints: RTCMediaConstraints {
        RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "false"],
                            optionalConstraints: nil)
    }

    func createOffer() async throws -> (type: String, sdp: String) {
        guard let pc else { throw RTCErr.failed }
        let c = audioConstraints
        let sdp: RTCSessionDescription = try await withCheckedThrowingContinuation { k in
            pc.offer(for: c) { s, e in
                if let s { k.resume(returning: s) } else { k.resume(throwing: e ?? RTCErr.failed) }
            }
        }
        try await setLocal(sdp)
        return ("offer", sdp.sdp)
    }

    func createAnswer() async throws -> (type: String, sdp: String) {
        guard let pc else { throw RTCErr.failed }
        let c = audioConstraints
        let sdp: RTCSessionDescription = try await withCheckedThrowingContinuation { k in
            pc.answer(for: c) { s, e in
                if let s { k.resume(returning: s) } else { k.resume(throwing: e ?? RTCErr.failed) }
            }
        }
        try await setLocal(sdp)
        return ("answer", sdp.sdp)
    }

    private func setLocal(_ sdp: RTCSessionDescription) async throws {
        guard let pc else { throw RTCErr.failed }
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            pc.setLocalDescription(sdp) { e in
                if let e { k.resume(throwing: e) } else { k.resume() }
            }
        }
    }

    func setRemote(type: String, sdp: String) async throws {
        guard let pc else { throw RTCErr.failed }
        let d = RTCSessionDescription(type: type == "answer" ? .answer : .offer, sdp: sdp)
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            pc.setRemoteDescription(d) { e in
                if let e { k.resume(throwing: e) } else { k.resume() }
            }
        }
    }

    func addRemoteCandidate(_ c: String, mid: String?, index: Int) {
        let cand = RTCIceCandidate(sdp: c, sdpMLineIndex: Int32(index), sdpMid: mid)
        pc?.add(cand) { _ in }
    }

    func setMuted(_ m: Bool) { track?.isEnabled = !m }

    func close() {
        track?.isEnabled = false
        pc?.close()
        pc = nil
        track = nil
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onCandidate?(candidate.sdp, candidate.sdpMid, Int(candidate.sdpMLineIndex))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed: onConnected?()
        case .disconnected: onDisconnected?()
        case .failed: onFailed?()
        default: break
        }
    }
}

#else

/// Заглушка: в сборку не подключён WebRTC (см. README_iOS_CALLS.md).
final class RTCEngine {
    static let available = false
    var onCandidate: ((String, String?, Int) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?
    var onFailed: (() -> Void)?
    static func setup() {}
    static func audioDidActivate(_ session: AVAudioSession) {}
    static func audioDidDeactivate(_ session: AVAudioSession) {}
    init(servers: [IceServer]) throws { throw RTCErr.unavailable }
    func createOffer() async throws -> (type: String, sdp: String) { throw RTCErr.unavailable }
    func createAnswer() async throws -> (type: String, sdp: String) { throw RTCErr.unavailable }
    func setRemote(type: String, sdp: String) async throws { throw RTCErr.unavailable }
    func addRemoteCandidate(_ c: String, mid: String?, index: Int) {}
    func setMuted(_ m: Bool) {}
    func close() {}
}

#endif

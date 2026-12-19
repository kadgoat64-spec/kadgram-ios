import Foundation
import PushKit
import CallKit
import AVFoundation
import UIKit
import WebKit

/// VoIP push (PushKit) + CallKit incoming-call handling.
///
/// Flow: worker sends APNs VoIP push -> iOS wakes the app here ->
/// we MUST report the call to CallKit immediately (iOS kills VoIP
/// push for apps that don't) -> system ringing screen like WhatsApp ->
/// Answer bridges into the web app (kadgramOpenCall) which accepts the
/// Firestore invite and joins the PeerJS media call.
///
/// Activation requires the signing provisioning profile to contain
/// Push (aps-environment) for the explicit App ID com.kadgram.app and
/// the APNs secrets on the worker. See PUSH-CALLS-SETUP.md. Without
/// that profile PushKit simply never delivers a token/push; the app
/// otherwise works normally.
final class CallManager: NSObject {
    static let shared = CallManager()

    private var registry: PKPushRegistry?
    private let provider: CXProvider
    private let callController = CXCallController()

    private(set) var voipToken: String? {
        get { UserDefaults.standard.string(forKey: "kadgram_voip_token") }
        set { UserDefaults.standard.set(newValue, forKey: "kadgram_voip_token") }
    }
    private var pendingCallId: String?
    private var pendingUUID: UUID?
    private var answered = false

    override init() {
        let config = CXProviderConfiguration(localizedName: "KADgram")
        config.supportsVideo = true
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = true
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    func start() {
        let reg = PKPushRegistry(queue: .main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        registry = reg
    }

    /// Hand the VoIP token to the web layer, which stores it in
    /// Firestore users/{uid}/devices (owner-only) after sign-in.
    func injectTokenIntoWeb() {
        guard let token = voipToken else { return }
        WebViewStore.shared.evaluate(
            "window.kadgramRegisterPushToken&&kadgramRegisterPushToken('ios','\(token)')")
    }

    private func openCallInWeb(callId: String, accept: Bool) {
        let js = "window.kadgramOpenCall&&kadgramOpenCall('\(callId)',\(accept ? "true" : "false"))"
        if WebViewStore.shared.webView != nil {
            WebViewStore.shared.evaluate(js)
        } else {
            // Cold start before the web view exists: ContentView loads
            // this URL and the web app reads ?call=&accept= itself.
            WebViewStore.shared.pendingURL = URL(
                string: "https://kadgram.pages.dev/?call=\(callId)&accept=\(accept ? 1 : 0)")
        }
    }
}

extension CallManager: PKPushRegistryDelegate {
    func pushRegistry(_ registry: PKPushRegistry,
                      didUpdate pushCredentials: PKPushCredentials,
                      for type: PKPushType) {
        guard type == .voIP else { return }
        voipToken = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        injectTokenIntoWeb()
    }

    func pushRegistry(_ registry: PKPushRegistry,
                      didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP { voipToken = nil }
    }

    func pushRegistry(_ registry: PKPushRegistry,
                      didReceiveIncomingPushWith payload: PKPushPayload,
                      for type: PKPushType,
                      completion: @escaping () -> Void) {
        let info = payload.dictionaryPayload
        let callId = info["callId"] as? String ?? ""
        let callerName = info["callerName"] as? String ?? "KADgram"
        let isVideo = (info["type"] as? String) == "video"
        pendingCallId = callId
        answered = false
        let uuid = UUID()
        pendingUUID = uuid

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVideo
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        // Mandatory: report to CallKit before completing, every time.
        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            if error != nil {
                // e.g. another call active; still must complete.
            }
            completion()
        }
    }
}

extension CallManager: CXProviderDelegate {
    func providerDidReset(_ provider: CXProvider) {
        pendingCallId = nil
        pendingUUID = nil
        answered = false
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        answered = true
        configureAudioSession()
        if let callId = pendingCallId, !callId.isEmpty {
            openCallInWeb(callId: callId, accept: true)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        if !answered, let callId = pendingCallId, !callId.isEmpty {
            WebViewStore.shared.evaluate(
                "window.kadgramDeclineCall&&kadgramDeclineCall('\(callId)')")
        }
        pendingCallId = nil
        pendingUUID = nil
        answered = false
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        // WebRTC inside WKWebView manages its own audio; nothing to do.
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {}

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat,
                                 options: [.allowBluetooth, .defaultToSpeaker])
        try? session.setActive(true)
    }
}

/// Shared handle to the single WKWebView so native call code can
/// bridge into the web app.
final class WebViewStore {
    static let shared = WebViewStore()
    weak var webView: WKWebView?
    var pendingURL: URL?

    func evaluate(_ js: String) {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}

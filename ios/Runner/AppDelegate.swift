import ActivityKit
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()
    ProviderAlerts.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ProviderAlerts") {
      ProviderAlerts.shared.bind(to: registrar)
    }
  }
}

@MainActor
private final class ProviderAlerts: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = ProviderAlerts()
  private static let sessionKey: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "barrr.providerAlerts",
    kSecAttrAccount as String: "providerUid",
  ]

  @available(iOS 17.2, *)
  private typealias LiveActivity = Activity<ProviderRequestAttributes>

  private lazy var providerUid = ProviderAlerts.restoreSession()
  private var sessionReported = false
  private var pendingOpen: (id: UUID, link: ProviderOfferLink)?
  private var channel: FlutterMethodChannel?
  private var capabilities: (enabled: Bool, token: String?) = (false, nil)
  private var started = false
  private var authListener: AuthStateDidChangeListenerHandle?
  private var matchedAuthUid: String?
  private var observers: [String: (token: Task<Void, Never>, state: Task<Void, Never>)] = [:]
  private var uploads: [String: (id: UUID, token: String, task: Task<Void, Never>)] = [:]
  private var registeredTokens: [String: String] = [:]

  func bind(to registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "barrr/provider_alerts", binaryMessenger: registrar.messenger())
    self.channel?.setMethodCallHandler(nil)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    registrar.addSceneDelegate(self)
    if #available(iOS 17.2, *) {
      reconcileActivities()
    }
  }

  func start() {
    guard !started else { return }
    started = true
    if #available(iOS 17.2, *) {
      refreshCapabilities()
      Task {
        for await token in LiveActivity.pushToStartTokenUpdates {
          refreshCapabilities(startToken: token)
        }
      }
      Task {
        for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
          refreshCapabilities(enabled: enabled)
        }
      }
      Task {
        let updates = LiveActivity.activityUpdates
        reconcileActivities()
        for await activity in updates {
          observe(activity)
        }
      }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "getCapabilities":
      if #available(iOS 17.2, *) { refreshCapabilities() }
      result(capabilityPayload)
    case "setProviderSession":
      if call.arguments == nil || call.arguments is NSNull {
        setSession(nil)
      } else if let uid = call.arguments as? String, !uid.isEmpty {
        setSession(uid)
      } else {
        result(FlutterError(code: "invalid_session", message: "Expected a UID string or null", details: nil))
        return
      }
      result(nil)
    case "takePendingOpen":
      let payload = pendingOpen?.link.payload
      pendingOpen = nil
      result(payload)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func setSession(_ uid: String?) {
    sessionReported = true
    if providerUid != uid || uid == nil {
      matchedAuthUid = nil
      for id in Array(observers.keys) { stopObserving(id) }
    }
    providerUid = uid
    Self.persistSession(uid)
    if pendingOpen?.link.recipientUid != uid { pendingOpen = nil }
    if #available(iOS 17.2, *) { reconcileActivities() }
  }

  private static func restoreSession() -> String? {
    var query = sessionKey
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func persistSession(_ uid: String?) {
    if let uid {
      let value = [kSecValueData as String: Data(uid.utf8)]
      if SecItemUpdate(sessionKey as CFDictionary, value as CFDictionary) == errSecItemNotFound {
        var item = sessionKey
        item[kSecValueData as String] = value[kSecValueData as String]
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
      }
    } else {
      SecItemDelete(sessionKey as CFDictionary)
    }
  }

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
             options: UIScene.ConnectionOptions?) -> Bool {
    receive(urls: options?.urlContexts.map(\.url) ?? [], warm: false)
  }

  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) -> Bool {
    receive(urls: contexts.map(\.url), warm: true)
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    if #available(iOS 17.2, *) {
      refreshCapabilities()
      reconcileActivities()
    }
  }

  private func receive(urls: [URL], warm: Bool) -> Bool {
    let offerURLs = urls.filter { $0.scheme == ProviderOfferLink.scheme }
    guard !offerURLs.isEmpty else { return false }
    if let link = offerURLs.lazy.compactMap(ProviderOfferLink.init(url:)).first,
       !sessionReported || link.recipientUid == providerUid {
      let id = UUID()
      pendingOpen = (id, link)
      if warm {
        channel?.invokeMethod("openOffer", arguments: link.payload) { [weak self] reply in
          if reply as? Bool == true, self?.pendingOpen?.id == id {
            self?.pendingOpen = nil
          }
        }
      }
    }
    return true
  }

  private var capabilityPayload: [String: Any] {
    ["liveActivityToken": capabilities.token.map { $0 as Any } ?? NSNull()]
  }

  @available(iOS 17.2, *)
  private func refreshCapabilities(enabled: Bool? = nil, startToken: Data? = nil) {
    let enabled = enabled ?? ActivityAuthorizationInfo().areActivitiesEnabled
    let token = enabled ? (startToken ?? LiveActivity.pushToStartToken).map(hexToken) : nil
    guard enabled != capabilities.enabled || token != capabilities.token else { return }
    capabilities = (enabled, token)
    channel?.invokeMethod("capabilitiesChanged", arguments: capabilityPayload)
  }

  @available(iOS 17.2, *)
  private func reconcileActivities() {
    connectAuth()
    for activity in LiveActivity.activities {
      observe(activity)
    }
  }

  @available(iOS 17.2, *)
  private func connectAuth() {
    guard FirebaseApp.app() != nil, authListener == nil else { return }
    authListener = Auth.auth().addStateDidChangeListener { [weak self] _, _ in
      Task { @MainActor in
        guard let self else { return }
        if let uid = self.providerUid {
          let authenticatedUid = Auth.auth().currentUser?.uid
          if authenticatedUid == uid {
            self.matchedAuthUid = uid
          } else if authenticatedUid != nil || self.matchedAuthUid == uid {
            self.setSession(nil)
            return
          }
        }
        self.reconcileActivities()
      }
    }
  }

  @available(iOS 17.2, *)
  private func observe(_ activity: LiveActivity) {
    let id = activity.id
    guard activity.activityState != .ended && activity.activityState != .dismissed else {
      stopObserving(id)
      return
    }
    let link = activity.attributes.offerLink
    guard link.hasValidIDs, link.recipientUid == providerUid, !isStale(activity) else {
      end(activity)
      return
    }
    // A push-to-start can wake the process without creating Flutter's scene/engine.
    // Use the same bundled flavor configuration FlutterFire would load; never sign in or out here.
    if FirebaseApp.app() == nil,
       let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
       let options = FirebaseOptions(contentsOfFile: path) {
      FirebaseApp.configure(options: options)
    }
    connectAuth()

    if observers[id] == nil {
      observers[id] = (
        Task {
          let updates = activity.pushTokenUpdates
          if let token = activity.pushToken { register(token, for: activity) }
          for await token in updates {
            register(token, for: activity)
          }
        },
        Task {
          for await state in activity.activityStateUpdates {
            if state == .ended || state == .dismissed {
              stopObserving(id)
              return
            }
            if state == .stale {
              end(activity)
              return
            }
          }
        }
      )
    }
    if let token = activity.pushToken { register(token, for: activity) }
  }

  @available(iOS 17.2, *)
  private func register(_ data: Data, for activity: LiveActivity) {
    let id = activity.id
    let link = activity.attributes.offerLink
    guard !Task.isCancelled, !data.isEmpty, canWrite(for: link) else { return }
    if isStale(activity) {
      end(activity)
      return
    }
    let token = hexToken(data)
    guard uploads[id]?.token != token else { return }
    if let upload = uploads.removeValue(forKey: id) {
      upload.task.cancel()
      registeredTokens[id] = nil
    }
    guard registeredTokens[id] != token else { return }
    let uploadId = UUID()
    uploads[id] = (uploadId, token, Task {
      defer {
        if uploads[id]?.id == uploadId { uploads[id] = nil }
      }
      await upload(token, for: activity)
    })
  }

  @available(iOS 17.2, *)
  private func upload(_ token: String, for activity: LiveActivity) async {
    let link = activity.attributes.offerLink
    let db = Firestore.firestore()
    let offer = db.collection("jobOffers").document(link.offerId)
    let delays: [UInt64] = [0, 250_000_000, 1_000_000_000]
    for delay in delays {
      if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
      guard !Task.isCancelled, canWrite(for: link) else { return }
      if isStale(activity) {
        end(activity)
        return
      }
      let snapshot: DocumentSnapshot
      do {
        snapshot = try await offer.getDocument(source: .server)
      } catch {
        guard !Task.isCancelled, canWrite(for: link) else { return }
        let failure = error as NSError
        if failure.domain == FirestoreErrorDomain,
           failure.code == FirestoreErrorCode.permissionDenied.rawValue {
          // A deleted or no-longer-owned offer is not readable by this provider.
          end(activity)
          return
        }
        continue
      }
      guard !Task.isCancelled, canWrite(for: link) else { return }
      let expiry = snapshot.get("expiresAt") as? Timestamp
      guard snapshot.exists, snapshot.get("status") as? String == "pending",
            snapshot.get("jobId") as? String == link.jobId,
            snapshot.get("technicianId") as? String == link.recipientUid,
            expiry.map({ $0.dateValue() > Date() }) ?? true, !isStale(activity) else {
        end(activity)
        return
      }
      do {
        try await db.collection("providerLiveActivities").document(link.offerId).setData([
          "providerId": link.recipientUid,
          "token": token,
        ])
        if !Task.isCancelled { registeredTokens[activity.id] = token }
        return
      } catch {
        // Re-read the offer before retrying; the server also handles closure racing this write.
      }
    }
  }

  private func canWrite(for link: ProviderOfferLink) -> Bool {
    link.hasValidIDs && link.recipientUid == providerUid && FirebaseApp.app() != nil
      && Auth.auth().currentUser?.uid == link.recipientUid
  }

  @available(iOS 17.2, *)
  private func isStale(_ activity: LiveActivity) -> Bool {
    let now = Date()
    return activity.activityState == .stale || activity.activityState == .ended
      || activity.activityState == .dismissed
      || (activity.content.staleDate.map { $0 <= now } ?? false)
      || (activity.content.state.expiration.map { $0 <= now } ?? false)
  }

  @available(iOS 17.2, *)
  private func end(_ activity: LiveActivity) {
    stopObserving(activity.id)
    Task { await activity.end(nil, dismissalPolicy: .immediate) }
  }

  private func stopObserving(_ id: String) {
    let observer = observers.removeValue(forKey: id)
    observer?.token.cancel()
    observer?.state.cancel()
    uploads.removeValue(forKey: id)?.task.cancel()
    registeredTokens[id] = nil
  }

  private func hexToken(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
  }
}

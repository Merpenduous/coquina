import AVFoundation
import AudioToolbox
import Flutter
import UIKit
import Speech
import Vision
import UserNotifications

/// Phase 7 (iPhone): the iOS halves of the app's own platform channels. Each answers the same channel name and
/// methods as its Android twin in android/app/src/main/kotlin/digital/bluegrass/coquina/, so the Dart side is shared:
///
///   digital.bluegrass.coquina/diagnostics   phoneFacts, lastExits      (DiagnosticsChannel.kt)
///   digital.bluegrass.coquina/screen        keepOn(bool)               (ScreenChannel.kt)
///   digital.bluegrass.coquina/battery       isLow                      (BatteryChannel.kt)
///   digital.bluegrass.coquina/notifications cook timers + meal-train reminders as scheduled local notifications
///                                           (NotificationsChannel.kt, TimerAlarmReceiver.kt, MealTrainReminders.kt)
///   digital.bluegrass.coquina/ocr           Snap a recipe: text in a photo, read on the phone (OcrChannel.kt; CoquinaOcr)
///   digital.bluegrass.coquina/voice         hands-free Cook mode: listen, speak (VoiceChannel.kt; CoquinaVoice)
///   digital.bluegrass.coquina/intake        URLs and documents the app is opened with, plus where the Share
///                                           Extension's App Group inbox is (IntakeChannel.kt; Dart: ios_intake.dart)
///
/// Registered from AppDelegate.didInitializeImplicitFlutterEngine as an in-app plugin, so it receives scene events
/// (URLs) through Flutter's UIScene plumbing like any plugin does.
///
/// Written on Windows without an iOS build (Phase 7): the first Codemagic build is its first compile.
final class CoquinaNative: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate, UNUserNotificationCenterDelegate {
  static let appGroup = "group.digital.bluegrass.coquina"
  static let shareInboxName = "ShareInbox"

  /// Kept for the life of the app (UNUserNotificationCenter.delegate is weak).
  private static var shared: CoquinaNative?

  private var notifications: FlutterMethodChannel?
  private let voice = CoquinaVoice()
  private let ocr = CoquinaOcr()
  private var intake: FlutterMethodChannel?

  /// The URL the app was launched with, handed to Dart once ("initial"), as Android hands over the launch intent.
  private var launchFacts: [String: Any]?
  private var launchAsked = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = CoquinaNative()
    shared = instance
    let messenger = registrar.messenger()
    instance.registerDiagnostics(messenger)
    instance.registerScreen(messenger)
    instance.registerBattery(messenger)
    instance.registerNotifications(messenger)
    instance.registerIntake(messenger)
    instance.voice.register(messenger)
    instance.ocr.register(messenger)
    registrar.addSceneDelegate(instance)
    UNUserNotificationCenter.current().delegate = instance
  }

  // MARK: - diagnostics (Settings > Sign-in details, Feedback)

  private func registerDiagnostics(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/diagnostics", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "phoneFacts": result(CoquinaNative.phoneFacts())
      // iOS keeps no app-readable record of past exits (Android's ApplicationExitInfo): Dart reads "none" (< 30).
      case "lastExits": result(["sdkInt": 0, "exits": [Any]()])
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The facts Dart's SignInDiagnostics.readPhoneFacts reads. No signing certificate or Play services on iOS; the
  /// "android" key carries "iOS <version>" (Dart leaves the Android-only lines out when it starts with "iOS ").
  static func phoneFacts() -> [String: Any] {
    let info = Bundle.main.infoDictionary ?? [:]
    let build = info["CFBundleVersion"] as? String ?? ""
    var facts: [String: Any] = [
      "packageName": Bundle.main.bundleIdentifier ?? "digital.bluegrass.coquina",
      "versionName": info["CFBundleShortVersionString"] as? String ?? "",
      "versionCode": Int(build) ?? 0,
      "signingSha1": [String](),
      "android": "\(UIDevice.current.systemName == "iPadOS" ? "iPadOS" : "iOS") \(UIDevice.current.systemVersion)",
      "device": "Apple \(modelIdentifier())",
    ]
    if let installer = installer() { facts["installer"] = installer }
    return facts
  }

  /// e.g. "iPhone16,1" (the simulator reports the model it simulates).
  private static func modelIdentifier() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
    var system = utsname()
    uname(&system)
    let mirror = Mirror(reflecting: system.machine)
    let id = mirror.children.reduce(into: "") { acc, element in
      if let value = element.value as? Int8, value != 0 { acc.append(Character(UnicodeScalar(UInt8(value)))) }
    }
    return id.isEmpty ? "unknown" : id
  }

  /// TestFlight builds carry a sandbox receipt; App Store builds a production one; an Xcode-installed build none.
  private static func installer() -> String? {
    #if DEBUG
      return "Xcode (debug build)"
    #else
      guard let receipt = Bundle.main.appStoreReceiptURL else { return nil }
      if receipt.lastPathComponent == "sandboxReceipt" { return "TestFlight" }
      return FileManager.default.fileExists(atPath: receipt.path) ? "App Store" : nil
    #endif
  }

  // MARK: - screen (cook mode keeps the screen on)

  private func registerScreen(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/screen", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "keepOn":
        let on = call.arguments as? Bool ?? false
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - battery (photo backup waits while it is low)

  private func registerBattery(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/battery", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isLow": DispatchQueue.main.async { result(CoquinaNative.batteryIsLow()) }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  /// BatteryChannel.kt's rule: low = not charging and at or under 15 %. On iPhone, Low Power Mode while unplugged
  /// counts as low too (it is the phone's own "save battery" switch). nil = the phone does not say. Main thread.
  static func batteryIsLow() -> Any {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    let level = device.batteryLevel
    switch device.batteryState {
    case .unknown: return NSNull()
    case .charging, .full: return false
    case .unplugged: break
    @unknown default: return NSNull()
    }
    if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
    if level < 0 { return NSNull() }
    return level <= 0.15
  }

  // MARK: - notifications (cook timers + meal-train reminders)

  /// iOS keeps at most 64 pending local notifications per app and silently drops the rest. Timers always get a slot:
  /// reminders may use [reminderCap] of them; when full, the reminder due last gives way (only to one due sooner).
  static let pendingLimit = 64
  static let reminderCap = 56
  private static let timerPrefix = "timer."
  private static let reminderPrefix = "reminder."

  private func registerNotifications(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/notifications", binaryMessenger: messenger)
    notifications = channel
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      func str(_ key: String) -> String? { args[key] as? String }
      func millis(_ key: String) -> Int64? { (args[key] as? NSNumber)?.int64Value }
      switch call.method {
      case "state":
        CoquinaNative.state { result($0) }
      case "requestPermission":
        CoquinaNative.requestPermission { result($0) }
      case "scheduleTimer":
        guard let id = str("id"), let endsAt = millis("endsAt") else {
          result(FlutterError(code: "args", message: "id and endsAt are required", details: nil))
          return
        }
        CoquinaNative.scheduleTimer(id: id, label: str("label") ?? "Kitchen", endsAt: endsAt)
        result(nil)
      case "cancelTimer":
        if let id = str("id") { CoquinaNative.remove(CoquinaNative.timerPrefix + id, pending: true) }
        result(nil)
      case "clearTimerNotification":
        if let id = str("id") { CoquinaNative.remove(CoquinaNative.timerPrefix + id, pending: false) }
        result(nil)
      case "notifyTimer":
        if let id = str("id") { CoquinaNative.notifyTimer(id: id, label: str("label") ?? "Kitchen") }
        result(nil)
      case "ring":
        CoquinaNative.ring()
        result(nil)
      case "openNotificationSettings":
        CoquinaNative.openNotificationSettings()
        result(nil)
      case "openExactAlarmSettings":
        // Android 12+ only ("Alarms & reminders"); canScheduleExact is always true here, so the link never shows.
        result(nil)
      case "scheduleReminder":
        guard let id = str("id"), let at = millis("atMillis"), let title = str("title") else {
          result(FlutterError(code: "args", message: "id, atMillis and title are required", details: nil))
          return
        }
        CoquinaNative.scheduleReminder(id: id, atMillis: at, title: title, text: str("text") ?? "") { result($0) }
      case "cancelReminder":
        if let id = str("id") { CoquinaNative.remove(CoquinaNative.reminderPrefix + id, pending: true) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// {canNotify, canScheduleExact, needsPermission}, as NotificationsChannel.kt answers. Before the person has been
  /// asked, canNotify is false and needsPermission true (Android 13+ before POST_NOTIFICATIONS is granted).
  private static func state(_ done: @escaping ([String: Bool]) -> Void) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let status = settings.authorizationStatus
      let allowed = status == .authorized || status == .provisional || status == .ephemeral
      let answer = [
        "canNotify": allowed && settings.alertSetting != .disabled,
        "canScheduleExact": true,
        "needsPermission": status == .notDetermined,
      ]
      DispatchQueue.main.async { done(answer) }
    }
  }

  /// Asks only while the person has never answered (iOS shows the prompt once); answers canNotify afterwards.
  private static func requestPermission(_ done: @escaping (Bool) -> Void) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      if settings.authorizationStatus != .notDetermined {
        state { done($0["canNotify"] ?? false) }
        return
      }
      center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
        state { done($0["canNotify"] ?? false) }
      }
    }
  }

  /// Kotlin TimerAlarms.notify's texts.
  private static func timerContent(id: String, label: String, immediate: Bool) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = "\(label) timer is done"
    content.body = "Tap to go back to your recipe."
    content.sound = .default
    content.userInfo = ["kind": "timer", "id": id, "label": label, "immediate": immediate]
    return content
  }

  /// TimerAlarms.schedule: the notification fires at [endsAt] whether or not the app runs (iOS has no exact alarm to
  /// wake the app; while the app is in front, willPresent hands it to Dart first, as TimerAlarmReceiver does).
  private static func scheduleTimer(id: String, label: String, endsAt: Int64) {
    let seconds = max(1.0, Double(endsAt) / 1000.0 - Date().timeIntervalSince1970)
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
    let request = UNNotificationRequest(
      identifier: timerPrefix + id, content: timerContent(id: id, label: label, immediate: false), trigger: trigger)
    makeRoom(for: request, isReminder: false) { ok in
      if ok { UNUserNotificationCenter.current().add(request) { _ in } }
    }
  }

  /// TimerAlarms.notify: shown now (Dart decided the alarm is real and notifications are allowed).
  private static func notifyTimer(id: String, label: String) {
    let request = UNNotificationRequest(
      identifier: timerPrefix + id, content: timerContent(id: id, label: label, immediate: true), trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in }
  }

  /// MealTrainReminders.schedule (REPLACE by work name): true when queued.
  private static func scheduleReminder(
    id: String, atMillis: Int64, title: String, text: String, _ done: @escaping (Bool) -> Void
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    content.sound = .default
    content.userInfo = ["kind": "reminder", "id": id]
    let seconds = max(1.0, Double(atMillis) / 1000.0 - Date().timeIntervalSince1970)
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
    let request = UNNotificationRequest(identifier: reminderPrefix + id, content: content, trigger: trigger)
    makeRoom(for: request, isReminder: true) { ok in
      guard ok else {
        DispatchQueue.main.async { done(false) }
        return
      }
      UNUserNotificationCenter.current().add(request) { error in
        DispatchQueue.main.async { done(error == nil) }
      }
    }
  }

  private static func fireDate(_ request: UNNotificationRequest) -> Date {
    if let t = request.trigger as? UNTimeIntervalNotificationTrigger, let d = t.nextTriggerDate() { return d }
    if let t = request.trigger as? UNCalendarNotificationTrigger, let d = t.nextTriggerDate() { return d }
    return .distantFuture
  }

  /// Keeps the pending list inside iOS's 64 (see [pendingLimit]). Replacing an id never needs room.
  private static func makeRoom(for request: UNNotificationRequest, isReminder: Bool, _ done: @escaping (Bool) -> Void) {
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { pending in
      let others = pending.filter { $0.identifier != request.identifier }
      let reminders = others.filter { $0.identifier.hasPrefix(reminderPrefix) }
      let full = others.count >= pendingLimit || (isReminder && reminders.count >= reminderCap)
      if !full {
        done(true)
        return
      }
      guard let latest = reminders.max(by: { fireDate($0) < fireDate($1) }) else {
        done(!isReminder)  // only timers pending: a reminder waits, a timer still goes in (iOS drops the latest)
        return
      }
      if !isReminder || fireDate(latest) > fireDate(request) {
        center.removePendingNotificationRequests(withIdentifiers: [latest.identifier])
        done(true)
      } else {
        done(false)
      }
    }
  }

  private static func remove(_ identifier: String, pending: Bool) {
    let center = UNUserNotificationCenter.current()
    if pending { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
    center.removeDeliveredNotifications(withIdentifiers: [identifier])
  }

  /// Kotlin TimerRinger (alarm tone for a few seconds + three buzzes), for when notifications are not allowed.
  private static func ring() {
    for i in 0..<3 {
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1500 * i)) {
        AudioServicesPlayAlertSound(SystemSoundID(1005))
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
      }
    }
  }

  private static func openNotificationSettings() {
    DispatchQueue.main.async {
      var target = UIApplication.openSettingsURLString
      if #available(iOS 16.0, *) { target = UIApplication.openNotificationSettingsURLString }
      if let url = URL(string: target) { UIApplication.shared.open(url) }
    }
  }

  // MARK: UNUserNotificationCenterDelegate

  /// A notification due while the app is in front. A scheduled timer goes to Dart first (TimerManager ignores a stale
  /// "+5 min" and then notifies or rings, exactly as on Android); if Dart does not take it, it is shown. Everything
  /// else (a timer Dart asked to show, a meal-train reminder) is shown as a banner with sound.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let show: UNNotificationPresentationOptions = [.banner, .list, .sound]
    let info = notification.request.content.userInfo
    guard info["kind"] as? String == "timer", info["immediate"] as? Bool != true,
      let id = info["id"] as? String, let channel = notifications
    else {
      completionHandler(show)
      return
    }
    DispatchQueue.main.async {
      channel.invokeMethod("timerAlarm", arguments: ["id": id, "label": info["label"] ?? NSNull()]) { reply in
        completionHandler((reply as? Bool) == true ? [] : show)
      }
    }
  }

  /// Tapping a notification just opens the app (Android's content intent opens MainActivity).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }

  // MARK: - intake (URLs, documents, the Share Extension's inbox)

  private func registerIntake(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/intake", binaryMessenger: messenger)
    intake = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "initial":
        // Once, as Android reads the launch intent once.
        let facts = self.launchAsked ? nil : self.launchFacts
        self.launchAsked = true
        self.launchFacts = nil
        result(facts)
      case "paths":
        result(CoquinaNative.paths())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// realpath(3), so the paths match what Dart's resolveSymbolicLinksSync gives (/private/var/..., never /var/...).
  /// URL.resolvingSymlinksInPath strips /private, which would make the own-file check miss.
  static func realPath(_ url: URL) -> String {
    guard let resolved = realpath(url.path, nil) else { return url.path }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  static func paths() -> [String: Any] {
    let fm = FileManager.default
    var answer: [String: Any] = ["packageName": Bundle.main.bundleIdentifier ?? ""]
    if let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
      // Databases, settings and photos all live under Library (path_provider's Application Support): never imported.
      answer["ownDirs"] = [realPath(library)]
    }
    if let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
      answer["documentsInbox"] = realPath(documents.appendingPathComponent("Inbox", isDirectory: true))
    }
    if let group = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
      let inbox = group.appendingPathComponent(shareInboxName, isDirectory: true)
      try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
      answer["shareInbox"] = realPath(inbox)
    }
    return answer
  }

  /// IntakeChannel.facts for a URL: a VIEW intent with that data (coquina://join/<code>, coquina://share/<entry>, or
  /// a file: URL of a document iOS copied into Documents/Inbox).
  private static func facts(for url: URL) -> [String: Any] {
    var facts: [String: Any] = [
      "action": "android.intent.action.VIEW",
      "data": url.absoluteString,
      "packageName": Bundle.main.bundleIdentifier ?? "",
    ]
    if let own = paths()["ownDirs"] { facts["ownDirs"] = own }
    return facts
  }

  private static func handles(_ url: URL) -> Bool {
    url.isFileURL || url.scheme?.lowercased() == "coquina"
  }

  private func receive(_ urls: [URL]) -> Bool {
    let ours = urls.filter(CoquinaNative.handles)
    guard !ours.isEmpty else { return false }
    for url in ours {
      let facts = CoquinaNative.facts(for: url)
      if !launchAsked {
        // Dart has not read the launch URL yet: the newest one waits for "initial".
        launchFacts = facts
      } else {
        intake?.invokeMethod("intent", arguments: facts)
      }
    }
    return true
  }

  // MARK: FlutterSceneLifeCycleDelegate

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let options = connectionOptions else { return false }
    return receive(options.urlContexts.map { $0.url })
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    return receive(URLContexts.map { $0.url })
  }
}

// MARK: - voice (Todd's change 1.0.6: hands-free Cook mode; VoiceChannel.kt is the Android twin)

/// digital.bluegrass.coquina/voice: one utterance at a time with SFSpeechRecognizer (on the device where the phone
/// supports it: requiresOnDeviceRecognition), and AVSpeechSynthesizer to read a step aloud.
final class CoquinaVoice: NSObject, AVSpeechSynthesizerDelegate {
  private let synth = AVSpeechSynthesizer()
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var listening: FlutterResult?
  private var speaking: FlutterResult?
  private var silence: Timer?
  private var guesses: [String] = []

  override init() {
    super.init()
    synth.delegate = self
  }

  func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/voice", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "available":
        let r = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer()
        result(["listen": r?.isAvailable ?? false, "speak": true])
      case "requestMic": self.requestMic(result)
      case "listen": self.listen(result)
      case "stopListening":
        self.finish(nil)
        result(nil)
      case "speak":
        let args = call.arguments as? [String: Any]
        self.speak(args?["text"] as? String ?? "", result)
      case "stopSpeaking":
        self.synth.stopSpeaking(at: .immediate)
        self.speakDone()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestMic(_ result: @escaping FlutterResult) {
    SFSpeechRecognizer.requestAuthorization { status in
      guard status == .authorized else {
        DispatchQueue.main.async { result(false) }
        return
      }
      AVAudioSession.sharedInstance().requestRecordPermission { ok in
        DispatchQueue.main.async { result(ok) }
      }
    }
  }

  private func listen(_ result: @escaping FlutterResult) {
    finish([])
    guard SFSpeechRecognizer.authorizationStatus() == .authorized,
          AVAudioSession.sharedInstance().recordPermission == .granted else {
      return result(FlutterError(code: "mic", message: "no microphone permission", details: nil))
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(), recognizer.isAvailable
    else {
      return result(FlutterError(code: "unavailable", message: "no speech recognizer", details: nil))
    }
    listening = result
    guesses = []
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
      try session.setActive(true, options: .notifyOthersOnDeactivation)
      let req = SFSpeechAudioBufferRecognitionRequest()
      req.shouldReportPartialResults = true
      if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
      request = req
      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      input.removeTap(onBus: 0)
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
      engine.prepare()
      try engine.start()
      task = recognizer.recognitionTask(with: req) { [weak self] res, error in
        DispatchQueue.main.async {
          guard let self = self else { return }
          if let res = res {
            self.guesses = res.transcriptions.map { $0.formattedString }
            if res.isFinal { return self.finish(self.guesses) }
            // A short pause after speech ends the utterance (the recognizer itself waits much longer).
            self.silence?.invalidate()
            self.silence = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
              self?.finish(self?.guesses ?? [])
            }
          } else if error != nil {
            self.finish(self.guesses)
          }
        }
      }
      // Nothing said for 8 s: give back nothing and let Dart listen again.
      silence = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.finish([]) }
    } catch {
      finish(nil)
      result(FlutterError(code: "speech", message: "\(error)", details: nil))
    }
  }

  /// Stops listening and answers the waiting call with [answer] (nil = [] ).
  private func finish(_ answer: [String]?) {
    silence?.invalidate()
    silence = nil
    if engine.isRunning {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
    }
    request?.endAudio()
    task?.cancel()
    request = nil
    task = nil
    let res = listening
    listening = nil
    res?(answer ?? [])
  }

  private func speak(_ text: String, _ result: @escaping FlutterResult) {
    speakDone()
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result(nil) }
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
    try? AVAudioSession.sharedInstance().setActive(true)
    speaking = result
    let u = AVSpeechUtterance(string: text)
    u.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
    synth.speak(u)
  }

  private func speakDone() {
    let res = speaking
    speaking = nil
    res?(nil)
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { self.speakDone() }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { self.speakDone() }
  }
}

// MARK: - text recognition (Todd's change 1.0.10: "Snap a recipe"; OcrChannel.kt is the Android twin)

/// digital.bluegrass.coquina/ocr: read{path} -> the text in a photo, read on the iPhone with Apple's Vision framework
/// (free, nothing leaves the phone).
final class CoquinaOcr {
  func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "digital.bluegrass.coquina/ocr", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "read" else { return result(FlutterMethodNotImplemented) }
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String,
            let image = UIImage(contentsOfFile: path), let cg = image.cgImage else {
        return result(FlutterError(code: "args", message: "no readable image", details: nil))
      }
      let request = VNRecognizeTextRequest { req, error in
        let lines = (req.results as? [VNRecognizedTextObservation] ?? [])
          .compactMap { $0.topCandidates(1).first?.string }
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(code: "ocr", message: "\(error)", details: nil))
          } else {
            result(lines.joined(separator: "\n"))
          }
        }
      }
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          // The app hands over an upright JPEG it made itself (rotation already applied), so the orientation is .up.
          try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([request])
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "ocr", message: "\(error)", details: nil)) }
        }
      }
    }
  }
}

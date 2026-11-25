import UIKit
import UniformTypeIdentifiers

/// Phase 7 (iPhone): Share -> Coquina. iOS's half of the Android SEND filters (a web link, text, or one export file).
///
/// An extension cannot hand anything to the app directly, so each share becomes one folder in the App Group container:
///
///   <group.digital.bluegrass.coquina>/ShareInbox/<millis>-<uuid>/share.json   {"text", "url", "files": [names]}
///   <group.digital.bluegrass.coquina>/ShareInbox/<millis>-<uuid>/<file name>  (at most one file, up to 250 MB)
///
/// written under a `.tmp-` name and renamed when complete, so the app never reads half a share. Then it asks iOS to
/// open coquina://share/<entry>; whether or not iOS lets an extension do that, the app reads the inbox at start and on
/// every resume (lib/features/common/ios_intake.dart, IosShareInbox), turns the entry into the intent Android would
/// have sent (a link beats a file, as on Android) and deletes it.
///
/// No UI of its own beyond the sheet closing: Android's Share opens the app straight away too.
///
/// Written on Windows without an iOS build (Phase 7): the first Codemagic build is its first compile.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
  static let appGroup = "group.digital.bluegrass.coquina"
  static let inboxName = "ShareInbox"
  static let manifestName = "share.json"
  /// Kotlin ImportCopy's cap (ChannelIntakePlatform.maxBytes).
  static let maxBytes: Int64 = 250 * 1024 * 1024

  /// The file types Info.plist's activation rule offers the extension for (besides links and text).
  static let fileTypes: [String] = [
    "public.zip-archive", "org.gnu.gnu-zip-archive", "public.json", "public.xml", "public.html",
    "public.comma-separated-values-text",
    "digital.bluegrass.coquina.paprikarecipes", "digital.bluegrass.coquina.paprikarecipe",
    "digital.bluegrass.coquina.mastercook-mxp", "digital.bluegrass.coquina.mastercook-mx2",
    "digital.bluegrass.coquina.mastercook-mz2", "digital.bluegrass.coquina.mealmaster-mmf",
    "digital.bluegrass.coquina.livingcookbook-fdx", "digital.bluegrass.coquina.livingcookbook-fdxz",
  ]

  private var started = false
  private let lock = NSLock()
  private var url: String?
  private var text: String?
  private var file: URL?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    collect()
  }

  // MARK: - reading the share

  private var providers: [NSItemProvider] {
    let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
    return items.flatMap { $0.attachments ?? [] }
  }

  private func collect() {
    let group = DispatchGroup()
    let staging = FileManager.default.temporaryDirectory.appendingPathComponent(
      "coquina-share-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

    for provider in providers {
      if let type = ShareViewController.fileTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
        group.enter()
        // A copy iOS makes for us; it is deleted when the handler returns, so it is copied out inside it.
        provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] tempURL, _ in
          defer { group.leave() }
          guard let self = self, let tempURL = tempURL else { return }
          self.keepFile(tempURL, suggestedName: provider.suggestedName, staging: staging)
        }
      } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] item, _ in
          defer { group.leave() }
          let link: URL? = (item as? URL) ?? (item as? NSURL).map { $0 as URL }
            ?? (item as? String).flatMap { URL(string: $0) }
            ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
          guard let self = self, let link = link, !link.isFileURL else { return }
          self.lock.lock()
          if self.url == nil { self.url = link.absoluteString }
          self.lock.unlock()
        }
      } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, _ in
          defer { group.leave() }
          let shared: String? = (item as? String) ?? (item as? NSAttributedString)?.string
            ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
          guard let self = self, let shared = shared, !shared.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          else { return }
          self.lock.lock()
          if self.text == nil { self.text = shared }
          self.lock.unlock()
        }
      }
    }

    group.notify(queue: .main) { [weak self] in
      guard let self = self else { return }
      let entry = self.writeEntry()
      try? FileManager.default.removeItem(at: staging)
      if let entry = entry { self.openApp(entry: entry) }
      self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
  }

  /// The first file only (Android's SEND carries one EXTRA_STREAM); too big = left out, as ImportCopy refuses it.
  private func keepFile(_ source: URL, suggestedName: String?, staging: URL) {
    lock.lock()
    let already = file != nil
    lock.unlock()
    if already { return }
    let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    if size > ShareViewController.maxBytes { return }
    let name = ShareViewController.safeName(suggestedName, fallback: source.lastPathComponent)
    let target = staging.appendingPathComponent(name)
    do {
      try? FileManager.default.removeItem(at: target)
      try FileManager.default.copyItem(at: source, to: target)
    } catch {
      return
    }
    lock.lock()
    if file == nil { file = target } else { try? FileManager.default.removeItem(at: target) }
    lock.unlock()
  }

  /// A plain file name (no folders, no leading dot), keeping the extension the importer may look at.
  static func safeName(_ suggested: String?, fallback: String) -> String {
    var name = (suggested?.isEmpty == false ? suggested! : fallback)
    name = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\u{0}")).joined(separator: "_")
    while name.hasPrefix(".") { name.removeFirst() }
    if name.isEmpty { name = "shared" }
    let fallbackExt = (fallback as NSString).pathExtension
    if (name as NSString).pathExtension.isEmpty, !fallbackExt.isEmpty { name += "." + fallbackExt }
    if name.count > 200 { name = String(name.suffix(200)) }
    return name
  }

  // MARK: - the App Group inbox

  /// Writes the entry (`.tmp-` first, then renamed); nil when there was nothing usable or no App Group.
  private func writeEntry() -> String? {
    let fm = FileManager.default
    guard url != nil || text != nil || file != nil,
      let container = fm.containerURL(forSecurityApplicationGroupIdentifier: ShareViewController.appGroup)
    else { return nil }
    let inbox = container.appendingPathComponent(ShareViewController.inboxName, isDirectory: true)
    let millis = Int64(Date().timeIntervalSince1970 * 1000)
    let entry = String(format: "%013lld", millis) + "-" + UUID().uuidString.lowercased()
    let temp = inbox.appendingPathComponent(".tmp-" + entry, isDirectory: true)
    let final = inbox.appendingPathComponent(entry, isDirectory: true)
    do {
      try fm.createDirectory(at: temp, withIntermediateDirectories: true)
      var files: [String] = []
      if let file = file {
        try fm.moveItem(at: file, to: temp.appendingPathComponent(file.lastPathComponent))
        files.append(file.lastPathComponent)
      }
      var manifest: [String: Any] = ["files": files]
      if let url = url { manifest["url"] = url }
      if let text = text { manifest["text"] = text }
      let data = try JSONSerialization.data(withJSONObject: manifest, options: [])
      try data.write(to: temp.appendingPathComponent(ShareViewController.manifestName), options: .atomic)
      try fm.moveItem(at: temp, to: final)
      return entry
    } catch {
      try? fm.removeItem(at: temp)
      return nil
    }
  }

  // MARK: - opening the app

  /// Share extensions have no supported way to open their app; walking the responder chain to UIApplication is what
  /// share extensions do in practice. Xcode requires APPLICATION_EXTENSION_API_ONLY = YES for an extension, so
  /// `UIApplication.open` does not compile here: the same method is looked up by selector and called through its
  /// implementation (iOS 18 ignores the old one-argument `openURL:`). Only UIApplication in the chain responds to it.
  /// If iOS refuses, the share still waits in the inbox for the next open/resume.
  private typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary,
                                              (@convention(block) (Bool) -> Void)?) -> Void

  private func openApp(entry: String) {
    guard let link = URL(string: "coquina://share/\(entry)") else { return }
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    var responder: UIResponder? = self
    while let r = responder {
      if r.responds(to: selector), let imp = r.method(for: selector) {
        let open = unsafeBitCast(imp, to: OpenURL.self)
        open(r, selector, link as NSURL, NSDictionary(), nil)
        return
      }
      responder = r.next
    }
  }
}

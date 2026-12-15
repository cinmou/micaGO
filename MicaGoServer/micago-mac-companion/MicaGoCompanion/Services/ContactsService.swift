import Foundation
import Contacts
import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// One contact's display info (name + addresses + optional normalized thumbnail hash).
/// Read-only, name + phones/emails + thumbnail only — never notes/addresses/birthdays.
struct ContactEntry: Identifiable, Hashable {
    let id: String              // CNContact identifier
    let stableID: String        // "mac:" + sha256(identifier).prefix(32)
    let name: String
    let rawAddresses: [String]  // original phone/email strings for display
    let avatarHash: String?     // lowercase SHA-256 of normalized thumbnail JPEG
}

struct ServerContactEntry: Codable, Hashable {
    let id: String
    let name: String
    let addresses: [String]
    let avatarHash: String?
}

struct ContactAvatarUpload: Hashable {
    let hash: String
    let mimeType: String
    let data: Data
}

/// A flattened (name, address) row used by the contact search UI.
struct ContactAddressRow: Identifiable, Hashable {
    let name: String
    let address: String     // raw address (server normalizes on rule upsert)
    var id: String { "\(name)|\(address)" }
}

/// Read-only Contacts cache for Companion name matching and the local backend's
/// contact-resolution & one-way sync APIs. Only names, phone/email addresses,
/// and small cropped thumbnails are fetched.
@MainActor
final class ContactsStore: ObservableObject {
    static let shared = ContactsStore()

    @Published private(set) var status: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    @Published private(set) var loaded = false
    @Published private(set) var contactCount = 0
    @Published private(set) var addressCount = 0
    @Published private(set) var avatarCount = 0
    @Published private(set) var lastRefreshedAt: Date?
    @Published private(set) var contactRevision = 0
    /// Last error text surfaced for diagnostics (e.g., TCC/code-signing failure).
    @Published private(set) var lastError: String?

    // normalized address -> display name; plus a last-10-digits fallback for
    // phone numbers that lack a country code on one side.
    private var byAddress: [String: String] = [:]
    private var byLast10: [String: String] = [:]
    private var entries: [ContactEntry] = []
    private(set) var avatarUploadsByHash: [String: ContactAvatarUpload] = [:]

    init() {
        NotificationCenter.default.addObserver(
            forName: .CNContactStoreDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.loadIfAuthorized() }
        }
    }

    var isAuthorized: Bool { status == .authorized }

    var statusDescription: String {
        switch status {
        case .notDetermined: return "not requested"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown"
        }
    }

    func refreshStatus() {
        status = CNContactStore.authorizationStatus(for: .contacts)
    }

    func requestAccess() {
        CNContactStore().requestAccess(for: .contacts) { [weak self] granted, error in
            Task { @MainActor in
                if let error {
                    self?.lastError = "requestAccess failed: \(error.localizedDescription)"
                    NSLog("[Contacts] requestAccess error: \(error)")
                }
                self?.refreshStatus()
                if granted { await self?.load() }
            }
        }
    }

    /// Opens System Settings → Privacy & Security → Contacts. macOS only lets an
    /// app present the permission prompt itself once (while status is
    /// `.notDetermined`); once denied/restricted the user must toggle access
    /// here, so the UI routes here rather than offering a dead "Allow" button.
    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
            NSWorkspace.shared.open(url)
        }
    }

    func loadIfAuthorized() async {
        refreshStatus()
        if isAuthorized { await load() }
    }

    func load() async {
        let result = await Task.detached(priority: .utility) { ContactsStore.fetch() }.value
        byAddress = result.byAddress
        byLast10 = result.byLast10
        entries = result.entries
        avatarUploadsByHash = result.avatarsByHash
        contactCount = result.entries.count
        addressCount = result.byAddress.count
        avatarCount = result.avatarsByHash.count
        lastRefreshedAt = Date()
        lastError = result.error
        loaded = true
        contactRevision &+= 1
    }

    /// Resolve a raw handle address to a contact name, or nil if unmatched.
    func displayName(forHandle handle: String) -> String? {
        let norm = ContactsStore.normalize(handle)
        if let n = byAddress[norm] { return n }
        let digits = handle.filter(\.isNumber)
        if digits.count >= 10 {
            if let n = byLast10[String(digits.suffix(10))] { return n }
        }
        return nil
    }

    /// Address rows matching a query (name or address substring). Empty query
    /// returns a capped slice so the search list isn't huge.
    func searchAddresses(_ query: String) -> [ContactAddressRow] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        var rows: [ContactAddressRow] = []
        for entry in entries {
            let nameMatch = q.isEmpty || entry.name.lowercased().contains(q)
            for addr in entry.rawAddresses {
                if nameMatch || addr.lowercased().contains(q) {
                    rows.append(ContactAddressRow(name: entry.name, address: addr))
                }
            }
            if rows.count >= 100 { break }
        }
        return rows
    }

    var serverEntries: [ServerContactEntry] {
        entries.map {
            ServerContactEntry(
                id: $0.stableID,
                name: $0.name,
                addresses: $0.rawAddresses,
                avatarHash: $0.avatarHash
            )
        }
    }

    // MARK: - Fetch (off the main actor)

    struct FetchResult {
        let byAddress: [String: String]
        let byLast10: [String: String]
        let entries: [ContactEntry]
        let avatarsByHash: [String: ContactAvatarUpload]
        let error: String?
    }

    nonisolated static func fetch() -> FetchResult {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactImageDataAvailableKey as CNKeyDescriptor,
            CNContactThumbnailImageDataKey as CNKeyDescriptor,
            CNContactImageDataKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)

        var byAddress: [String: String] = [:]
        var byLast10: [String: String] = [:]
        var entries: [ContactEntry] = []
        var avatarsByHash: [String: ContactAvatarUpload] = [:]
        var thumbHits = 0
        var fullImageFallbacks = 0
        var linkedCardFallbacks = 0
        var normalizeFailures = 0

        do {
            try store.enumerateContacts(with: request) { contact, _ in
                autoreleasepool {
                    let name = displayName(for: contact)
                    var raws: [String] = []
                    for phone in contact.phoneNumbers {
                        let raw = phone.value.stringValue
                        guard !raw.isEmpty else { continue }
                        raws.append(raw)
                        byAddress[normalize(raw)] = name
                        let digits = raw.filter(\.isNumber)
                        if digits.count >= 10 { byLast10[String(digits.suffix(10))] = name }
                    }
                    for email in contact.emailAddresses {
                        let raw = email.value as String
                        guard !raw.isEmpty else { continue }
                        raws.append(raw)
                        byAddress[normalize(raw)] = name
                    }
                    guard !raws.isEmpty else { return }

                    var avatarHash: String?
                    var normalized: ContactAvatarUpload?
                    if let thumb = contact.thumbnailImageData, !thumb.isEmpty {
                        normalized = normalizeThumbnail(thumb)
                        if normalized != nil { thumbHits += 1 }
                    }
                    if normalized == nil, let full = contact.imageData, !full.isEmpty {
                        normalized = normalizeThumbnail(full)
                        if normalized != nil { fullImageFallbacks += 1 }
                    }
                    if let normalized {
                        avatarHash = normalized.hash
                        if avatarsByHash[normalized.hash] == nil {
                            avatarsByHash[normalized.hash] = normalized
                        }
                    } else if contact.imageDataAvailable
                                || (contact.thumbnailImageData?.isEmpty == false)
                                || (contact.imageData?.isEmpty == false) {
                        normalizeFailures += 1
                    }

                    entries.append(ContactEntry(
                        id: contact.identifier,
                        stableID: stableContactID(contact.identifier),
                        name: name,
                        rawAddresses: raws,
                        avatarHash: avatarHash
                    ))
                }
            }
        } catch {
            let message = "enumerateContacts failed: \(error.localizedDescription)"
            NSLog("[Contacts] \(message)")
            entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return FetchResult(byAddress: byAddress, byLast10: byLast10, entries: entries, avatarsByHash: avatarsByHash, error: message)
        }

        // Unified contacts across multiple accounts (iCloud / CardDAV / Exchange)
        // can pick a linked sub-card without a photo as the preferred image card.
        // Scan non-unified cards only when some entries still lack an avatar.
        let missingAddresses: Set<String> = Set(
            entries.filter { $0.avatarHash == nil }
                .flatMap { $0.rawAddresses.map(normalize) }
                .filter { !$0.isEmpty }
        )
        if !missingAddresses.isEmpty {
            let unlinkedReq = CNContactFetchRequest(keysToFetch: [
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactImageDataAvailableKey as CNKeyDescriptor,
                CNContactThumbnailImageDataKey as CNKeyDescriptor,
                CNContactImageDataKey as CNKeyDescriptor,
            ])
            unlinkedReq.unifyResults = false
            var fallbackByAddr: [String: ContactAvatarUpload] = [:]
            try? store.enumerateContacts(with: unlinkedReq) { card, _ in
                autoreleasepool {
                    let cardAddrs = (card.phoneNumbers.map { normalize($0.value.stringValue) }
                                     + card.emailAddresses.map { normalize($0.value as String) })
                        .filter { missingAddresses.contains($0) }
                    guard !cardAddrs.isEmpty else { return }
                    var normalized: ContactAvatarUpload?
                    if let thumb = card.thumbnailImageData, !thumb.isEmpty {
                        normalized = normalizeThumbnail(thumb)
                    }
                    if normalized == nil, let full = card.imageData, !full.isEmpty {
                        normalized = normalizeThumbnail(full)
                    }
                    guard let normalized else { return }
                    for addr in cardAddrs where fallbackByAddr[addr] == nil {
                        fallbackByAddr[addr] = normalized
                    }
                }
            }
            if !fallbackByAddr.isEmpty {
                for i in entries.indices where entries[i].avatarHash == nil {
                    if let found = entries[i].rawAddresses.compactMap({ fallbackByAddr[normalize($0)] }).first {
                        if avatarsByHash[found.hash] == nil {
                            avatarsByHash[found.hash] = found
                        }
                        entries[i] = ContactEntry(
                            id: entries[i].id,
                            stableID: entries[i].stableID,
                            name: entries[i].name,
                            rawAddresses: entries[i].rawAddresses,
                            avatarHash: found.hash
                        )
                        linkedCardFallbacks += 1
                    }
                }
            }
        }

        NSLog("[Contacts] fetched=%d uniqueAvatars=%d thumbHits=%d fullFallback=%d linkedFallback=%d normalizeFailed=%d",
              entries.count, avatarsByHash.count, thumbHits, fullImageFallbacks, linkedCardFallbacks, normalizeFailures)
        entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return FetchResult(byAddress: byAddress, byLast10: byLast10, entries: entries, avatarsByHash: avatarsByHash, error: nil)
    }

    nonisolated static func stableContactID(_ identifier: String) -> String {
        let digest = SHA256.hash(data: Data(identifier.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "mac:\(hex.prefix(32))"
    }

    /// Normalizes any macOS/iOS contact image (JPEG, PNG with alpha, HEIC, Display P3,
    /// Memoji, Contact Poster) into an 8-bit sRGB <=256px JPEG thumbnail (~10-25 KB).
    nonisolated static func normalizeThumbnail(_ raw: Data) -> ContactAvatarUpload? {
        guard let cgImage = decodeCGImage(raw) else { return nil }
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 0, srcH > 0 else { return nil }

        let maxSide: CGFloat = 256
        let scale = min(1.0, maxSide / CGFloat(max(srcW, srcH)))
        let dstW = max(1, Int((CGFloat(srcW) * scale).rounded()))
        let dstH = max(1, Int((CGFloat(srcH) * scale).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: dstW,
                height: dstH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }
        // Composite transparent images (e.g. Memoji/PNG stickers) onto a clean white backdrop.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: dstW, height: dstH))
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))

        guard let rendered = ctx.makeImage(),
              let jpeg = encodeJPEG(rendered, quality: 0.82),
              !jpeg.isEmpty,
              jpeg.count <= 256 * 1024 else {
            return nil
        }
        let digest = SHA256.hash(data: jpeg)
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return ContactAvatarUpload(hash: hash, mimeType: "image/jpeg", data: jpeg)
    }

    nonisolated private static func decodeCGImage(_ raw: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(raw as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return thumb
            }
            if let full = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return full
            }
        }
        if let nsImage = NSImage(data: raw),
           let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg
        }
        return nil
    }

    nonisolated private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    nonisolated static func displayName(for contact: CNContact) -> String {
        let full = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces)
        if !full.isEmpty { return full }
        if !contact.nickname.isEmpty { return contact.nickname }
        if !contact.organizationName.isEmpty { return contact.organizationName }
        return "(unnamed)"
    }

    /// Mirrors the server's handle normalization so matches are consistent:
    /// emails lowercased; phones keep a leading "+" and digits only.
    nonisolated static func normalize(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if s.contains("@") { return s.lowercased() }
        var out = ""
        for (i, ch) in s.enumerated() {
            if ch.isNumber { out.append(ch) }
            else if ch == "+" && i == 0 { out.append(ch) }
        }
        return out.isEmpty ? s.lowercased() : out
    }
}

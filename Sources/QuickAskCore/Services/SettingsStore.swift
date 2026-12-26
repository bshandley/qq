import Foundation
import Observation

@MainActor
@Observable
public final class SettingsStore {
    public var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onSettingsChanged?(settings)
        }
    }

    public var onSettingsChanged: ((AppSettings) -> Void)?

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.homeDirectoryForCurrentUser
            let newURL = appSupport
                .appendingPathComponent("qq", isDirectory: true)
                .appendingPathComponent("settings.json")
            let legacyURL = appSupport
                .appendingPathComponent("QuickAsk", isDirectory: true)
                .appendingPathComponent("settings.json")

            // Migrate existing settings cleanly if user upgraded from QuickAsk -> qq
            if !FileManager.default.fileExists(atPath: newURL.path),
               FileManager.default.fileExists(atPath: legacyURL.path) {
                try? FileManager.default.createDirectory(
                    at: newURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? FileManager.default.copyItem(at: legacyURL, to: newURL)
            }
            self.fileURL = newURL
        }

        if let loaded = Self.load(from: self.fileURL) {
            self.settings = loaded
        } else {
            self.settings = AppSettings()
            self.save()
        }
    }

    public var activeProfile: EndpointProfile {
        settings.activeProfile
    }

    public func selectProfile(_ id: UUID) {
        guard settings.profiles.contains(where: { $0.id == id }) else { return }
        settings.selectedProfileID = id
    }

    public func addProfile(_ profile: EndpointProfile) {
        settings.profiles.append(profile)
        settings.selectedProfileID = profile.id
    }

    public func duplicateProfile(_ profile: EndpointProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = "\(profile.name) Copy"
        addProfile(copy)
    }

    public func deleteProfile(id: UUID) {
        guard settings.profiles.count > 1 else { return }
        settings.profiles.removeAll { $0.id == id }
        if !settings.profiles.contains(where: { $0.id == settings.selectedProfileID }) {
            settings.selectedProfileID = settings.profiles[0].id
        }
    }

    public func updateProfile(_ profile: EndpointProfile) {
        guard let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        settings.profiles[index] = profile
    }

    public func save() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            NSLog("QuickAsk: Failed to save settings: \(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> AppSettings? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            var decoded = try JSONDecoder().decode(AppSettings.self, from: data)
            if decoded.profiles.isEmpty {
                decoded.profiles = EndpointProfile.defaultProfiles()
                decoded.selectedProfileID = decoded.profiles[0].id
            } else if !decoded.profiles.contains(where: { $0.id == decoded.selectedProfileID }) {
                decoded.selectedProfileID = decoded.profiles[0].id
            }
            return decoded
        } catch {
            NSLog("QuickAsk: Failed to load settings: \(error.localizedDescription)")
            return nil
        }
    }
}

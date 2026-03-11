import AppKit
import Foundation
import UniformTypeIdentifiers

final class FileExplorerState: ObservableObject {
    @Published var currentDirectory: URL
    @Published var videoFiles: [URL] = []
    @Published var selectedURL: URL?

    private static let lastDirectoryKey = "HighSpeedWebCam.lastVideoDirectory"
    private static let videoExtensions = ["mov", "mp4", "m4v", "avi", "mkv"]

    init() {
        if let saved = UserDefaults.standard.url(forKey: Self.lastDirectoryKey),
           (try? saved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            currentDirectory = saved
        } else {
            currentDirectory = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        }
        loadVideoFiles()
    }

    func loadVideoFiles() {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: currentDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            videoFiles = []
            return
        }
        videoFiles = contents
            .filter { url in
                Self.videoExtensions.contains(url.pathExtension.lowercased())
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func changeDirectory(to url: URL) {
        currentDirectory = url
        saveLastDirectory()
        loadVideoFiles()
        selectedURL = nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = currentDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        changeDirectory(to: url)
    }

    func selectFile(at url: URL) {
        selectedURL = url
    }

    private func saveLastDirectory() {
        UserDefaults.standard.set(currentDirectory, forKey: Self.lastDirectoryKey)
    }

    func recordDirectory(from fileURL: URL) {
        let dir = fileURL.deletingLastPathComponent()
        if dir != currentDirectory {
            currentDirectory = dir
            UserDefaults.standard.set(currentDirectory, forKey: Self.lastDirectoryKey)
            loadVideoFiles()
        } else {
            UserDefaults.standard.set(currentDirectory, forKey: Self.lastDirectoryKey)
        }
        selectedURL = fileURL
    }
}

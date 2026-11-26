import AppKit
import UniformTypeIdentifiers

struct StructureAnalysisDocumentService {
    @MainActor
    func chooseResultURL() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Import Music Structure"
        panel.message = "Choose the result.json exported for the current audio. Sections will appear as regions."
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func read(_ url: URL, requiresAccess: Bool) async throws -> Data {
        let task = Task.detached(priority: .userInitiated) {
            let lease = try SecurityScopedResourceLease(url: url, requiresAccess: requiresAccess)
            return try withExtendedLifetime(lease) {
                try Task.checkCancellation()
                return try Data(contentsOf: url)
            }
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }
}

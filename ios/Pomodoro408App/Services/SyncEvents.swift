import Foundation
import Network
import os

extension AppCoordinator {
    func watchSyncEvents() async {
        guard isCloudConfigured,
              let base = URL(string: serverBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return }
        let token = KeychainTokenStore.loadToken()
        guard !token.isEmpty else { return }
        let version = syncConnectionVersion
        let log = Logger(subsystem: "com.pomodoro408", category: "SyncEvents")
        var request = URLRequest(url: base.appendingPathComponent("api/v1/sync/events"))
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 45
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var delay = 2
        while !Task.isCancelled && version == syncConnectionVersion {
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if [401, 403, 404, 405].contains(http.statusCode) {
                    log.warning("Sync events unavailable, HTTP \(http.statusCode)")
                    return
                }
                guard http.statusCode == 200, http.mimeType == "text/event-stream" else {
                    throw URLError(.badServerResponse)
                }
                for try await line in bytes.lines {
                    guard !Task.isCancelled, version == syncConnectionVersion else { return }
                    guard line.hasPrefix("data:") else { continue }
                    let event = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard event == "ready" || event == "changed" else { continue }
                    delay = 2
                    triggerAutoSync()
                }
            } catch {
                guard !Task.isCancelled else { return }
                log.warning("Sync stream interrupted: \(error.localizedDescription, privacy: .public)")
            }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(60, delay * 2)
        }
    }

    func monitorNetwork() async {
        let monitor = NWPathMonitor()
        let (updates, continuation) = AsyncStream<Bool>.makeStream()
        monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
        monitor.start(queue: DispatchQueue(label: "com.pomodoro408.network"))
        defer { monitor.cancel(); continuation.finish() }
        await Self.onNetworkRecovery(updates) {
            guard isCloudConfigured else { return }
            syncConnectionVersion += 1
            triggerAutoSync()
        }
    }

    static func onNetworkRecovery(_ updates: AsyncStream<Bool>, perform: () -> Void) async {
        var online: Bool?
        for await available in updates {
            guard !Task.isCancelled else { return }
            if online == false && available { perform() }
            online = available
        }
    }
}

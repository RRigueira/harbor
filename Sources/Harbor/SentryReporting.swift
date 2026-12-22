import Foundation
import Sentry

enum SentryReporting {
    static let dsn = ""

    static var resolvedDSN: String {
        let plistDSN = Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String
        if let plistDSN, !plistDSN.isEmpty { return plistDSN }
        return dsn
    }

    static func install() {
        let resolved = resolvedDSN
        guard !resolved.isEmpty else { return }
        SentrySDK.start { options in
            options.dsn = resolved
            options.debug = false
            options.sendDefaultPii = false
            options.enableUncaughtNSExceptionReporting = true
            options.enableAppHangTracking = false
            options.enableCaptureFailedRequests = false
            options.tracesSampleRate = 0
            options.releaseName = releaseName
            #if DEBUG
            options.environment = "debug"
            #else
            options.environment = "release"
            #endif
            options.beforeSend = { event in
                event.serverName = nil
                event.user = nil
                return event
            }
        }
    }

    static var releaseName: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "harbor@\(short)+\(build)"
    }

    static func capture(message: String) {
        guard !resolvedDSN.isEmpty else { return }
        SentrySDK.capture(message: redact(message))
    }

    static func redact(_ text: String) -> String {
        var out = text
        let home = NSHomeDirectory()
        if !home.isEmpty {
            out = out.replacingOccurrences(of: home, with: "~")
        }
        if out.count > 1500 {
            out = String(out.prefix(1500)) + "…"
        }
        return out
    }
}

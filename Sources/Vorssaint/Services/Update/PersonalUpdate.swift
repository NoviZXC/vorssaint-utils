// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 NoviZXC
// Personal build only, not part of upstream Vorssaint.

import Foundation

/// The personal build is rebuilt from each new stable Vorssaint release by a
/// local job (`Tools/personal-update.sh`, run weekly by launchd). "Check for
/// Updates" starts that same job now instead of looking at official releases.
enum PersonalUpdate {
    static let jobLabel = "io.github.novizxc.vorssaint-update"

    static var isActive: Bool { !AppInfo.isDeveloperBuild }

    /// Marks the run as asked for, so the script also reports "already up to
    /// date", which the weekly run keeps quiet about.
    private static var manualMarker: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/vorssaint-personal-update/manual")
    }

    /// Starts the launchd job out of process, so it can quit and replace this app.
    static func runNow() {
        try? FileManager.default.createDirectory(at: manualMarker.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: manualMarker.path, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "gui/\(getuid())/\(jobLabel)"]
        process.terminationHandler = { finished in
            guard finished.terminationStatus != 0 else { return }
            NSLog("Personal update job is not installed; run Tools/personal-update.sh --install-agent")
        }
        try? process.run()
    }
}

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

    /// Starts the launchd job out of process, so it can quit and replace this
    /// app. If the job isn't installed, nothing happens.
    static func runNow() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "gui/\(getuid())/\(jobLabel)"]
        try? process.run()
    }
}

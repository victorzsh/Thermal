import Foundation

/// Plain-language descriptions of the background processes macOS runs.
///
/// A list of the heaviest processes is useless to most people if the top entry
/// is called `cloudd`. These names are not secret — each one has a well-known
/// job — but nothing in the system tells you what it is, and the obvious next
/// step is to search the web and land on a page telling you it is malware.
///
/// Only processes whose identity is stable across macOS releases are listed.
/// A wrong description would be worse than none, so anything uncertain is left
/// out and simply shows no caption.
enum ProcessGlossary {
    static func describe(_ name: String) -> String? {
        if let exact = entries[name] { return exact }
        // Spotlight's workers are numbered (`mdworker_shared`), and a few
        // daemons carry a suffix, so a prefix match catches the family.
        for (key, value) in prefixes where name.hasPrefix(key) {
            return value
        }
        return nil
    }

    private static let entries: [String: String] = [
        // iCloud and sync
        "cloudd": "Syncs your iCloud data — it gets busy after big changes or a new sign-in.",
        "bird": "Uploads and downloads iCloud Drive files in the background.",
        "nsurlsessiond": "Runs downloads and uploads apps started in the background.",
        "fileproviderd": "Syncs files for cloud services like Dropbox, OneDrive and Google Drive.",
        "cloudphotod": "Syncs your photo library with iCloud Photos.",
        "apsd": "Keeps the connection Apple uses to deliver push notifications.",
        "akd": "Handles signing in to your Apple Account.",
        "accountsd": "Manages the accounts you have added — Mail, iCloud, Google and so on.",
        "syncdefaultsd": "Syncs app settings between your Apple devices.",

        // Media and Photos
        "mediaanalysisd": "Analyses your photos and videos to recognise people, places and objects.",
        "photoanalysisd": "Builds your Photos library's Memories and People albums.",
        "photolibraryd": "Manages the Photos library itself.",
        "VTDecoderXPCService": "Decodes video for whatever app is playing it.",
        "coreaudiod": "Runs all audio in and out of this Mac.",

        // Spotlight and suggestions
        "mds": "Spotlight's index — it works hard after big file changes, then settles.",
        "mds_stores": "Stores Spotlight's search index.",
        "spotlightknowledged": "Feeds Spotlight what it knows about your apps and documents.",
        "corespotlightd": "Indexes content apps hand to Spotlight.",
        "suggestd": "Learns what to suggest in Spotlight, Mail and Safari.",
        "duetexpertd": "Predicts what you are about to do, for Siri Suggestions and shortcuts.",
        "knowledge-agent": "Records on-device usage patterns that drive suggestions.",
        "proactived": "Powers proactive suggestions across the system.",

        // Graphics and windows
        "WindowServer": "Draws every window on screen. Rises with animation and video.",
        "WindowManager": "Runs Stage Manager and window tiling.",
        "Dock": "The Dock, Mission Control and Launchpad.",
        "Finder": "The Finder — desktop icons and file windows.",
        "loginwindow": "Runs your login session. Quitting it logs you out.",
        "SystemUIServer": "Draws the status items in the menu bar.",
        "controlcenter": "The Control Center menu bar item.",

        // Security
        "syspolicyd": "Checks that apps you open are signed and safe to run.",
        "trustd": "Validates the certificates behind secure connections.",
        "amfid": "Verifies app signatures as they launch.",
        "securityd": "Guards the Keychain and your stored passwords.",
        "XProtectService": "Apple's built-in malware scanner.",
        "kernel_task": "The kernel. High CPU here is usually macOS absorbing cycles to cool down.",
        "launchd": "Starts and supervises every other process. It is the first one to run.",

        // Networking and sharing
        "rapportd": "Powers Continuity — Handoff, Universal Clipboard and Sidecar.",
        "sharingd": "Runs AirDrop, Handoff and screen sharing.",
        "bluetoothd": "Manages Bluetooth devices.",
        "netbiosd": "Announces this Mac on Windows file-sharing networks.",
        "mDNSResponder": "Finds printers, AirPlay devices and other machines on your network.",
        "configd": "Watches your network connections and reconfigures them as they change.",

        // Power, updates, storage
        "powerd": "Manages sleep, wake and battery behaviour.",
        "backupd": "Runs Time Machine backups.",
        "softwareupdated": "Checks for and downloads macOS updates.",
        "installd": "Installs apps and updates.",
        "storagekitd": "Manages disks and volumes.",
        "diskarbitrationd": "Mounts and unmounts drives as you plug them in.",
        "revisiond": "Keeps document version history for apps that support it.",
        "distnoted": "Passes notifications between processes.",
        "notifyd": "Delivers system notifications between processes.",
        "runningboardd": "Decides which apps get to keep running and at what priority.",
        "opendirectoryd": "Looks up user accounts and groups.",
        "hidd": "Handles keyboard, trackpad and mouse input.",
        "audiomxd": "Mixes audio for apps that play in the background.",
        "heard": "Listens for \"Hey Siri\".",
        "assistantd": "Runs Siri.",
        "talagent": "Restores your windows where you left them.",
        "universalaccessd": "Runs the accessibility features.",
        "thermald": "Watches the machine's temperature.",

        // Developer
        "SourceKitService": "Xcode's code completion and syntax checking.",
        "sourcekit-lsp": "Answers your editor's questions about Swift code.",
        "swift-frontend": "The Swift compiler doing the actual compiling.",
        "clangd": "Answers your editor's questions about C and C++ code.",
        "rust-analyzer": "Answers your editor's questions about Rust code.",
        "node": "A Node.js program — the command tells you which one.",
        "CoreSimulatorService": "Runs and supervises the iOS Simulator devices.",
        "SpringBoard": "The home screen inside an iOS simulator.",
        "launchd_sim": "The launchd of a booted simulator — the root of its process tree.",
    ]

    private static let prefixes: [String: String] = [
        "mdworker": "A Spotlight worker indexing one file at a time.",
        "com.apple.WebKit.WebContent": "One web page's content, run in its own process for safety.",
        "com.apple.WebKit": "Part of WebKit, the engine behind Safari and in-app browsers.",
        "com.apple.Safari": "Part of Safari.",
        "Google Chrome Helper": "One Chrome tab or extension.",
        "com.apple.CoreSimulator": "Part of the iOS Simulator machinery.",
        "com.apple.quicklook": "Generates the previews you see in the Finder and Quick Look.",
        "com.apple.audio": "Part of the system's audio handling.",
        "com.apple.photoanalysisd": "Analyses your Photos library.",
    ]
}

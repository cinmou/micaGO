import Foundation

enum AppDefaultsKey {
    static let language = "appLanguage"
    static let developerModeEnabled = "developerModeEnabled"
    static let sidebarLastSelection = "sidebar.lastSelection"

    static let dashboardStatsDays = "dashboard.statsDays"
    static let dashboardStatsShowIncoming = "dashboard.statsShowIncoming"
    static let dashboardStatsShowOutgoing = "dashboard.statsShowOutgoing"

    static let vpnOverrides = "vpnOverrides"
    static let hiddenLANEndpoints = "hiddenLANEndpoints"

    static let serverBinaryPath = "serverBinaryPath"
    static let autoStartServer = "autoStartServer"
    static let autoRestartServer = "autoRestartServer"
    static let launchHidden = "launchHidden"
    static let hideDockIcon = "hideDockIcon"
    static let serverBindAddress = "serverBindAddress"
    static let resumeAfterAppUpdate = "backend.resumeAfterAppUpdate"

    static let autoLaunchMessages = "autoLaunchMessages"
    static let keepAwakeEnabled = "keepAwakeEnabled"

    static let tunnelStartWithServer = "tunnelStartWithServer"
    static let tunnelStopWithServer = "tunnelStopWithServer"
    static let tailscaleServeOrigin = "tailscaleServeOrigin"
    static let tailscaleServeTarget = "tailscaleServeTarget"

    static let debugTestContactEnabled = "debug.testContactEnabled"

    static let syncControlRulesFilter = "syncControl.rulesFilter"
    static let syncControlAddSheetTab = "syncControl.addSheetTab"
}

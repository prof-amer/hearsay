import SwiftUI

struct AboutSettingsView: View {
    @ObservedObject private var license = LicenseService.shared
    @AppStorage(UserDefaultsKeys.updateChannel) private var selectedUpdateChannelRawValue = AppConstants.defaultReleaseChannel.rawValue
    @ObservedObject private var updateCoordinator = ServiceContainer.shared.managedUpdateCoordinator
    @State private var isLogoHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The channel updates use: the organization's channel, then the user's choice, then the recommendation.
    private var selectedUpdateChannel: AppConstants.ReleaseChannel {
        _ = selectedUpdateChannelRawValue
        return updateCoordinator.effectiveChannel.value
    }

    private var updateChannelBinding: Binding<AppConstants.ReleaseChannel> {
        Binding(
            get: { selectedUpdateChannel },
            set: { newChannel in
                guard selectedUpdateChannel != newChannel, !updateCoordinator.policy.isChannelLocked else { return }
                selectedUpdateChannelRawValue = newChannel.rawValue
                UpdateChecker.shared?.resetUpdateCycleAfterSettingsChange()
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsPageHeader(String(localized: "About"))
            Divider()

            Form {
                Section {
                VStack(spacing: 12) {
                    WaveformLogoView(isActive: isLogoHovering && !reduceMotion)
                        .frame(width: 96, height: 96)
                        .scaleEffect(isLogoHovering && !reduceMotion ? 1.05 : 1.0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: isLogoHovering)
                        .onHover { isLogoHovering = $0 }
                        // Decorative: the app name follows right below.
                        .accessibilityHidden(true)

                    Text("TypeWhisper")
                        .font(.title)
                        .fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)

                    if license.isSupporter, let tier = license.supporterTier {
                        SupporterBadgeView(tier: tier)
                    }

                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
                    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
                    let channelSuffix = AppConstants.releaseChannel.versionDisplayName.map { " - \($0)" } ?? ""
                    Text("Version \(version) (\(build))\(channelSuffix)")
                        .foregroundStyle(.secondary)

                    if let previewRelease = AppConstants.previewRelease {
                        Link(destination: previewRelease.url) {
                            Text("Release \(previewRelease.tag)")
                        }
                        .font(.caption)
                    }

                    if let coordinator = WhatsNewCoordinator.shared {
                        WhatsNewButton(coordinator: coordinator)
                    }

                    Text(String(localized: "Fast, private speech-to-text for your Mac. Transcribe with local or cloud engines, process text with AI prompts, and insert directly into any app."))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 400)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

                #if !APPSTORE
                Section {
                let updatePolicy = updateCoordinator.policy
                let checkRefusal = updateCoordinator.checkRefusal
                Picker(String(localized: "Update Channel"), selection: updateChannelBinding) {
                    ForEach(updatePolicy.selectableChannels(current: selectedUpdateChannel), id: \.self) { channel in
                        Text(channel.selectionDisplayName)
                            .tag(channel)
                    }
                }
                .pickerStyle(.menu)
                .disabled(updatePolicy.isChannelLocked)
                .managedLockAccessibilityHint(isLocked: updatePolicy.isChannelLocked, reason: nil)

                Text(selectedUpdateChannel.updateDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if updatePolicy.isChannelLocked {
                    ManagedByOrganizationLabel()
                } else if updatePolicy.allowedChannels != nil {
                    ManagedByOrganizationLabel(text: String(localized: "Your organization limits the available update channels."))
                }

                if let checkRefusal {
                    ManagedByOrganizationLabel(text: checkRefusal)
                } else if let version = updateCoordinator.announcedVersion {
                    ManagedByOrganizationLabel(text: String(localized: "TypeWhisper \(version) is available."))
                }

                HStack {
                    Spacer()
                    Button(String(localized: "Check for Updates...")) {
                        UpdateChecker.shared?.checkForUpdates()
                    }
                    .disabled(checkRefusal != nil || UpdateChecker.shared?.canCheckForUpdates() != true)
                    .managedLockAccessibilityHint(isLocked: checkRefusal != nil, reason: checkRefusal)
                    Spacer()
                }
            }
                #endif

                Section {
                HStack {
                    Spacer()
                    Button {
                        openSetupWizard()
                    } label: {
                        Label(
                            localizedAppText("Open Setup Wizard", de: "Einrichtungsassistent öffnen"),
                            systemImage: "sparkles"
                        )
                    }
                    Spacer()
                }

                Text(localizedAppText(
                    "Run the first-time setup flow again without changing your saved settings.",
                    de: "Starte den Einrichtungsassistenten erneut, ohne deine gespeicherten Einstellungen zu ändern."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

                Section {
                VStack(spacing: 4) {
                    Text(String(localized: "\u{00A9} 2024-2026 TypeWhisper Contributors"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(String(localized: "Licensed under the GNU General Public License v3.0"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                }
            }
            .formStyle(.grouped)
            .padding(.horizontal, SettingsLayoutMetrics.pagePadding)
            .padding(.bottom, SettingsLayoutMetrics.pagePadding)
        }
        .frame(minWidth: 500, minHeight: 300)
    }

    private func openSetupWizard() {
        UserDefaults.standard.set(0, forKey: UserDefaultsKeys.setupWizardCurrentStep)
        NotificationCenter.default.post(name: .resetSetupWizardWindow, object: nil)
        ManagedAppWindowOpener.shared.open(id: "setup")
    }
}

private struct WhatsNewButton: View {
    @ObservedObject var coordinator: WhatsNewCoordinator

    var body: some View {
        Button("New in TypeWhisper") {
            NotificationCenter.default.post(name: .whatsNewRequested, object: nil)
        }
        .disabled(coordinator.operationInProgress)
    }
}

/// The two opening quotation marks of the Hearsay logo, one per speaker.
/// The app icon uses the same outline.
enum HearsayMark {
    static let colors = [
        Color(red: 1, green: 122.0 / 255.0, blue: 89.0 / 255.0), // #FF7A59
        Color(red: 1, green: 233.0 / 255.0, blue: 208.0 / 255.0), // #FFE9D0
    ]

    /// The outline of one mark (0 or 1) in a square with y growing downwards.
    static func quotePath(_ index: Int, in square: CGRect) -> CGPath {
        let radius = square.width * 0.225
        let center = CGPoint(
            x: square.minX + square.width * (index == 0 ? 0.225 : 0.775),
            y: square.minY + square.height * 0.655
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * radius, y: center.y + y * radius)
        }
        // Bezier handle length for a quarter circle.
        let k: CGFloat = 0.5523

        let path = CGMutablePath()
        path.move(to: point(-1, 0))
        path.addCurve(to: point(0.62, -2.35), control1: point(-1, -1.25), control2: point(-0.35, -2.1))
        path.addLine(to: point(0.9, -1.8))
        path.addCurve(to: point(0, -1), control1: point(0.35, -1.65), control2: point(0.02, -1.4))
        path.addCurve(to: point(1, 0), control1: point(k, -1), control2: point(1, -k))
        path.addCurve(to: point(0, 1), control1: point(1, k), control2: point(k, 1))
        path.addCurve(to: point(-1, 0), control1: point(-k, 1), control2: point(-1, k))
        path.closeSubpath()
        return path
    }
}

/// The Hearsay logo: the app icon's tile with its two quotation marks. The type keeps its
/// upstream name so that the places showing it merge unchanged.
///
/// When `isActive` is true the marks take turns moving, like two people talking.
struct WaveformLogoView: View {
    var isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let markSide = side * 0.62
            let square = CGRect(x: 0, y: 0, width: markSide, height: markSide)

            TimelineView(.animation(paused: !isActive)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                        .fill(LinearGradient(
                            colors: [
                                Color(red: 46.0 / 255.0, green: 53.0 / 255.0, blue: 99.0 / 255.0), // #2E3563
                                Color(red: 23.0 / 255.0, green: 26.0 / 255.0, blue: 53.0 / 255.0), // #171A35
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                    ZStack {
                        ForEach(HearsayMark.colors.indices, id: \.self) { index in
                            Path(HearsayMark.quotePath(index, in: square))
                                .fill(HearsayMark.colors[index])
                                .offset(y: -lift(index, time: time) * side)
                        }
                    }
                    .frame(width: markSide, height: markSide)
                }
                .frame(width: side, height: side)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    /// How far a mark is raised, as a share of the logo: one goes up while the other rests.
    private func lift(_ index: Int, time: Double) -> CGFloat {
        guard isActive else { return 0 }
        let wave = sin(time * 3.2) * (index == 0 ? 1 : -1)
        return CGFloat(max(0, wave)) * 0.07
    }
}

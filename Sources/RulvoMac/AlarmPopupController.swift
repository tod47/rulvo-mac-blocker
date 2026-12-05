import AppKit
import AVFoundation
import Foundation
import SwiftUI

enum MacThemeColorParser {
    static func rgb(from hex: String) -> (r: Double, g: Double, b: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    static func color(from hex: String?, fallback: Color) -> Color {
        guard let hex, let (r, g, b) = rgb(from: hex) else { return fallback }
        return Color(red: r, green: g, blue: b)
    }

    static func blended(hex: String, towardWhite amount: Double) -> Color? {
        guard let (r, g, b) = rgb(from: hex) else { return nil }
        let t = min(max(amount, 0), 1)
        return Color(
            red: r + (1 - r) * t,
            green: g + (1 - g) * t,
            blue: b + (1 - b) * t
        )
    }
}

struct ResolvedAlarmCardPalette: Equatable {
    let surface: Color
    let primary: Color
    let onPrimary: Color
    let softContainer: Color
    let headlineText: Color
    let handleColor: Color

    static func resolve(
        theme: MacRestrictionExchange.ThemeColors,
        colorScheme: ColorScheme
    ) -> Self {
        let fallbackPrimary = Color(red: 0.14, green: 0.23, blue: 0.40) // #233A66
        let fallbackSoft = Color(red: 0.86, green: 0.88, blue: 0.93)

        if colorScheme == .dark {
            let darkPrimary = MacThemeColorParser.color(
                from: theme.darkPrimaryHex,
                fallback: MacThemeColorParser.blended(hex: theme.primaryHex, towardWhite: 0.55)
                    ?? Color(red: 0.72, green: 0.78, blue: 0.90)
            )
            let darkSurface = MacThemeColorParser.color(
                from: theme.darkSurfaceHex,
                fallback: Color(red: 0.13, green: 0.15, blue: 0.20)
            )
            let darkSoft = MacThemeColorParser.color(
                from: theme.darkSoftAccentHex,
                fallback: darkPrimary.opacity(0.20)
            )
            return Self(
                surface: darkSurface,
                primary: darkPrimary,
                onPrimary: Color(red: 0.08, green: 0.10, blue: 0.14),
                softContainer: darkSoft,
                headlineText: Color.white.opacity(0.95),
                handleColor: Color.white.opacity(0.24)
            )
        } else {
            let primary = MacThemeColorParser.color(from: theme.primaryHex, fallback: fallbackPrimary)
            let soft = MacThemeColorParser.color(
                from: theme.softAccentHex,
                fallback: MacThemeColorParser.blended(hex: theme.primaryHex, towardWhite: 0.82) ?? fallbackSoft
            )
            return Self(
                surface: .white,
                primary: primary,
                onPrimary: .white,
                softContainer: soft,
                headlineText: Color(red: 0.11, green: 0.12, blue: 0.15),
                handleColor: Color.black.opacity(0.16)
            )
        }
    }
}

@MainActor
final class MacAlarmSoundPlayer {
    private var audioPlayer: AVAudioPlayer?
    private var fallbackTimer: Timer?
    private var autoStopWorkItem: DispatchWorkItem?
    private(set) var isRinging = false
    var onRingingStateChanged: ((Bool) -> Void)?

    private static let maxRingDuration: TimeInterval = 30.0

    func startRinging(soundFileName: String?, kind: MacRestrictionExchange.AlarmKind) {
        stop()

        let resolvedURL = Self.resolveAudioURL(soundFileName: soundFileName, kind: kind)
        if let url = resolvedURL, let player = try? AVAudioPlayer(contentsOf: url) {
            player.numberOfLoops = -1
            player.volume = 1.0
            player.prepareToPlay()
            if player.play() {
                audioPlayer = player
                setRinging(true)
                scheduleAutoStop()
                return
            }
        }

        // Clean system chime fallback when Rulvo.app or bundled audio is unavailable.
        playSystemChimeOnce()
        let timer = Timer(timeInterval: 1.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playSystemChimeOnce()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
        setRinging(true)
        scheduleAutoStop()
    }

    func stop() {
        autoStopWorkItem?.cancel()
        autoStopWorkItem = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        audioPlayer?.stop()
        audioPlayer = nil
        setRinging(false)
    }

    private func setRinging(_ active: Bool) {
        guard isRinging != active else { return }
        isRinging = active
        onRingingStateChanged?(active)
    }

    private func scheduleAutoStop() {
        autoStopWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        autoStopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxRingDuration, execute: work)
    }

    private func playSystemChimeOnce() {
        if let sound = NSSound(named: NSSound.Name("Glass")) ?? NSSound(named: NSSound.Name("Ping")) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    static func resolveAudioURL(soundFileName: String?, kind: MacRestrictionExchange.AlarmKind) -> URL? {
        let candidateNames: [String]
        if let soundFileName, !soundFileName.isEmpty {
            candidateNames = [soundFileName] + defaultCandidateNames(for: kind)
        } else {
            candidateNames = defaultCandidateNames(for: kind)
        }

        // 1. Check RulvoMac's own bundle resources first (in case bundled directly).
        for name in candidateNames {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            if let url = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? "caf" : ext) {
                return url
            }
        }

        // 2. Locate installed Rulvo iPad app on Apple Silicon Mac (/Applications/Rulvo.app/Wrapper/*.app/).
        var searchBases: [URL] = []
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MacRestrictionExchange.originalBundleIdentifier) {
            searchBases.append(appURL)
        }
        let standardPath = URL(filePath: "/Applications/Rulvo.app", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: standardPath.path), !searchBases.contains(standardPath) {
            searchBases.append(standardPath)
        }

        let fm = FileManager.default
        for appURL in searchBases {
            let wrapperDir = appURL.appendingPathComponent("Wrapper", isDirectory: true)
            if let wrappedApps = try? fm.contentsOfDirectory(at: wrapperDir, includingPropertiesForKeys: nil) {
                for wrapped in wrappedApps where wrapped.pathExtension.lowercased() == "app" {
                    for name in candidateNames {
                        let fileURL = wrapped.appendingPathComponent(name)
                        if fm.fileExists(atPath: fileURL.path) { return fileURL }
                    }
                }
            }
            let resourcesDir = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
            for name in candidateNames {
                let fileURL = resourcesDir.appendingPathComponent(name)
                if fm.fileExists(atPath: fileURL.path) { return fileURL }
            }
        }

        // 3. macOS built-in Glass sound as clean fallback.
        let systemGlass = URL(filePath: "/System/Library/Sounds/Glass.aiff")
        return fm.fileExists(atPath: systemGlass.path) ? systemGlass : nil
    }

    private static func defaultCandidateNames(for kind: MacRestrictionExchange.AlarmKind) -> [String] {
        switch kind {
        case .rest:
            return ["hengshui-rest-start.caf", "hengshui-class-end.caf", "international-break.caf"]
        case .study:
            return ["hengshui-study-start-zh.caf", "hengshui-study-start.caf", "international-focus-start.caf"]
        case .classStart, .exam:
            return ["hengshui-class-start.caf", "hengshui-class-start-notification.caf", "international-focus-start.caf"]
        case .test:
            return ["hengshui-rest-start.caf", "hengshui-class-start.caf"]
        }
    }
}

@MainActor
@Observable
final class AlarmPopupViewModel {
    var event: MacRestrictionExchange.AlarmEvent
    var theme: MacRestrictionExchange.ThemeColors
    var playSound: Bool
    var isRinging: Bool
    var timeLabel: String
    var isVisible: Bool = false

    init(
        event: MacRestrictionExchange.AlarmEvent,
        theme: MacRestrictionExchange.ThemeColors,
        playSound: Bool,
        isRinging: Bool
    ) {
        self.event = event
        self.theme = theme
        self.playSound = playSound
        self.isRinging = isRinging
        self.timeLabel = Self.formatTime(event.fireDate)
    }

    static func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

/// Presents a bottom-right floating alarm card modeled directly after Rulvo Android's `AlertSheet`
/// (minus background image and hero bell), tinted dynamically with the user's current Rulvo theme color.
@MainActor
final class AlarmPopupController {
    private var panel: NSPanel?
    private var viewModel: AlarmPopupViewModel?
    private let soundPlayer = MacAlarmSoundPlayer()

    var isShowing: Bool {
        panel?.isVisible == true
    }

    func present(
        event: MacRestrictionExchange.AlarmEvent,
        theme: MacRestrictionExchange.ThemeColors,
        playSound: Bool
    ) {
        let shouldRing = playSound && !event.isSilent
        let vm = AlarmPopupViewModel(
            event: event,
            theme: theme,
            playSound: shouldRing,
            isRinging: shouldRing
        )
        self.viewModel = vm

        soundPlayer.onRingingStateChanged = { [weak vm] active in
            vm?.isRinging = active
        }
        if shouldRing {
            soundPlayer.startRinging(soundFileName: event.soundFileName, kind: event.kind)
        } else {
            soundPlayer.stop()
        }

        let cardWidth: CGFloat = 372
        let cardHeight: CGFloat = 248
        let containerSize = NSSize(width: cardWidth + 32, height: cardHeight + 32)

        let rootView = FloatingAlarmCardContainer(
            viewModel: vm,
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )
        let hosting = NSHostingController(rootView: rootView)

        let activePanel: NSPanel
        if let existing = panel {
            existing.contentViewController = hosting
            activePanel = existing
        } else {
            let newPanel = NSPanel(
                contentRect: NSRect(origin: .zero, size: containerSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = false
            newPanel.level = .statusBar
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.isMovable = false
            newPanel.contentViewController = hosting
            panel = newPanel
            activePanel = newPanel
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let frame = screen?.visibleFrame {
            let margin: CGFloat = 8
            let origin = NSPoint(
                x: frame.maxX - containerSize.width - margin,
                y: frame.minY + margin
            )
            activePanel.setFrame(NSRect(origin: origin, size: containerSize), display: true)
        }

        activePanel.orderFrontRegardless()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
            vm.isVisible = true
        }
    }

    func updateTheme(_ theme: MacRestrictionExchange.ThemeColors) {
        viewModel?.theme = theme
    }

    func dismiss() {
        soundPlayer.stop()
        guard let vm = viewModel else {
            panel?.orderOut(nil)
            return
        }
        withAnimation(.easeIn(duration: 0.20)) {
            vm.isVisible = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self else { return }
            if self.viewModel?.isVisible != true {
                self.panel?.orderOut(nil)
            }
        }
    }
}

private struct FloatingAlarmCardContainer: View {
    let viewModel: AlarmPopupViewModel
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var sheetDragY: CGFloat = 0

    var body: some View {
        let palette = ResolvedAlarmCardPalette.resolve(theme: viewModel.theme, colorScheme: colorScheme)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            cardBody(palette: palette)
                .offset(y: viewModel.isVisible ? sheetDragY : 260)
                .opacity(viewModel.isVisible ? 1 : 0)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            guard abs(value.translation.height) > abs(value.translation.width) else { return }
                            let dy = value.translation.height
                            sheetDragY = dy > 0 ? dy : dy * 0.18
                        }
                        .onEnded { value in
                            if sheetDragY > 52 || value.predictedEndTranslation.height > 120 {
                                onDismiss()
                            } else {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    sheetDragY = 0
                                }
                            }
                        }
                )
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cardBody(palette: ResolvedAlarmCardPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top pill handle (centered)
            HStack {
                Spacer()
                Capsule()
                    .fill(palette.handleColor)
                    .frame(width: 40, height: 5)
                Spacer()
            }
            .padding(.top, 10)
            .padding(.bottom, 14)

            // Row 1: Kind Tag + Animated Ringing Bars + Time
            HStack(spacing: 10) {
                bellKindTag(palette: palette)
                if viewModel.playSound {
                    RingingBarsView(isAnimating: viewModel.isRinging, color: palette.primary)
                } else {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.primary.opacity(0.65))
                }
                Spacer()
                Text(viewModel.timeLabel)
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.headlineText)
            }

            Spacer().frame(height: 14)

            // Row 2: Main Title
            Text(viewModel.event.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(palette.headlineText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer().frame(height: 6)

            // Row 3: Mode Subtitle (themed primary color)
            Text(viewModel.event.modeLine)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer().frame(height: 18)

            // Row 4: Slide-to-Stop Pill
            SlideToStopBellView(
                label: viewModel.playSound ? "滑动关闭铃声" : "滑动关闭提示",
                releaseLabel: "松手关闭",
                palette: palette,
                onStop: onDismiss
            )
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(width: 372)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(palette.surface)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.18), radius: 18, x: 0, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06), lineWidth: 1)
        )
    }

    private func bellKindTag(palette: ResolvedAlarmCardPalette) -> some View {
        let quiet = viewModel.event.kind.isQuietStyle
        let fill = quiet ? palette.softContainer : palette.primary
        let foreground = quiet ? palette.headlineText : palette.onPrimary
        return HStack(spacing: 6) {
            Image(systemName: viewModel.playSound ? "bell.fill" : "bell.slash.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(viewModel.event.kind.tagTitle)
                .font(.system(size: 14, weight: .bold))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(fill))
    }
}

private struct RingingBarsView: View {
    let isAnimating: Bool
    let color: Color

    var body: some View {
        if isAnimating {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate * 1.9
                bars(phase: phase)
            }
        } else {
            bars(phase: nil)
        }
    }

    private func bars(phase: Double?) -> some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                let level: CGFloat = if let phase {
                    0.35 + 0.65 * CGFloat(abs(sin((phase + Double(index) * 0.33) * .pi)))
                } else {
                    [0.55, 0.35, 0.72][index]
                }
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 4, height: 16 * level)
            }
        }
        .frame(width: 20, height: 16, alignment: .bottom)
    }
}

private struct SlideToStopBellView: View {
    let label: String
    let releaseLabel: String
    let palette: ResolvedAlarmCardPalette
    let onStop: () -> Void

    private let trackHeight: CGFloat = 56
    private let thumbSize: CGFloat = 48
    private let inset: CGFloat = 4

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var completed = false

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - thumbSize - inset * 2)
            let threshold = travel * 0.68
            let progress = min(max(dragOffset / travel, 0), 1)
            let atThreshold = dragOffset >= threshold

            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(palette.softContainer)

                // Trailing gradient fill
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [palette.primary.opacity(0.72), palette.primary],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: thumbSize + inset * 2 + dragOffset)

                // Centered prompt label
                Text(atThreshold || completed ? releaseLabel : label)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, thumbSize + 10)
                    .opacity(completed ? 0 : max(0, 1 - progress * 1.85))

                // Draggable circular thumb
                Circle()
                    .fill(palette.primary)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: palette.primary.opacity(0.28), radius: isDragging ? 2 : 5, y: 2)
                    .overlay(
                        Image(systemName: completed ? "checkmark" : "arrow.right")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(palette.onPrimary)
                    )
                    .scaleEffect(isDragging ? 0.96 : 1.0)
                    .offset(x: inset + dragOffset)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        guard !completed else { return }
                        isDragging = true
                        dragOffset = min(max(0, value.translation.width), travel)
                    }
                    .onEnded { value in
                        guard !completed else { return }
                        isDragging = false
                        let flicked = value.predictedEndTranslation.width > travel * 0.85 && dragOffset > travel * 0.30
                        if dragOffset >= threshold || flicked {
                            completed = true
                            withAnimation(.easeOut(duration: 0.14)) {
                                dragOffset = travel
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                onStop()
                            }
                        } else {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .onTapGesture(count: 2) {
                guard !completed else { return }
                completed = true
                withAnimation(.easeOut(duration: 0.14)) {
                    dragOffset = travel
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    onStop()
                }
            }
        }
        .frame(height: trackHeight)
    }
}

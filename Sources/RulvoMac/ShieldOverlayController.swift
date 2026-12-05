import AppKit
import SwiftUI

struct ShieldNoticeContent: Equatable {
    let targetName: String
    let subtitle: String
    let remainingText: String?
    let icon: NSImage?
    let isWebsite: Bool
    let enforcementText: String
}

/// Presents a native frosted-glass floating Shield overlay whenever an app or website is blocked,
/// echoing the iOS Screen Time Shield experience on macOS.
@MainActor
final class ShieldOverlayController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var lastShownKey: String?
    private var lastShownAt: Date?

    func show(
        _ content: ShieldNoticeContent,
        onReturnToRulvo: @escaping () -> Void
    ) {
        let now = Date()
        let key = "\(content.isWebsite ? "web" : "app"):\(content.targetName)"
        if let lastShownKey, let lastShownAt,
           lastShownKey == key,
           now.timeIntervalSince(lastShownAt) < 1.2,
           panel?.isVisible == true {
            scheduleAutoDismiss()
            return
        }
        self.lastShownKey = key
        self.lastShownAt = now

        let view = ShieldOverlayCardView(
            content: content,
            onReturnToRulvo: { [weak self] in
                self?.dismiss()
                onReturnToRulvo()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        let hosting = NSHostingController(rootView: view)
        let targetSize = NSSize(width: 420, height: 270)

        let activePanel: NSPanel
        if let existing = panel {
            existing.contentViewController = hosting
            activePanel = existing
        } else {
            let newPanel = NSPanel(
                contentRect: NSRect(origin: .zero, size: targetSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.level = .statusBar
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.isMovableByWindowBackground = true
            newPanel.contentViewController = hosting
            panel = newPanel
            activePanel = newPanel
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let frame = screen?.visibleFrame {
            let origin = NSPoint(
                x: frame.midX - targetSize.width / 2,
                y: frame.midY - targetSize.height / 2 + 40
            )
            activePanel.setFrame(NSRect(origin: origin, size: targetSize), display: true)
        }
        activePanel.orderFrontRegardless()
        scheduleAutoDismiss()
    }

    func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        panel?.orderOut(nil)
    }

    private func scheduleAutoDismiss() {
        dismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }
}

private struct ShieldOverlayCardView: View {
    let content: ShieldNoticeContent
    let onReturnToRulvo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                if let icon = content.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                        Image(systemName: content.isWebsite ? "globe" : "app.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 60, height: 60)
                }

                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white, Color.orange)
                    .offset(x: 6, y: 6)
            }

            VStack(spacing: 6) {
                Text("「\(content.targetName)」已被格律屏蔽")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(content.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let remaining = content.remainingText {
                    Text(remaining)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                        .foregroundStyle(.orange)
                }
            }

            Text(content.enforcementText)
                .font(.caption)
                .foregroundStyle(.tertiary)

            HStack(spacing: 12) {
                Button("返回格律") {
                    onReturnToRulvo()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button("知道了") {
                    onDismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
        .padding(24)
        .frame(width: 420, height: 270)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}

import AppKit
import SwiftUI

struct PopoverView: View {
    @ObservedObject var engine: BorderlineEngine
    let onQuit: () -> Void

    private let widthOptions: [CGFloat] = [1, 2, 3, 4]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if !engine.isAccessibilityTrusted {
                accessibilityBanner
                Divider()
            }

            if engine.appGroups.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(engine.appGroups) { group in
                            AppGroupCard(group: group, engine: engine)
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 560)
            }

            Divider()
            footer
        }
        .frame(width: 430)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.dashed")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Text("Borderline")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

            Button {
                engine.refreshWindowListForUI()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("Refresh window list")

            Toggle("", isOn: $engine.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help(engine.isEnabled ? "Disable borders" : "Enable borders")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)

                Text("Accessibility needed for titles & edge-fit")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()
            }

            HStack(spacing: 6) {
                Text("Drag Borderline into the Accessibility list.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Grant Access") {
                    engine.openAccessibilitySetup()
                }
                .controlSize(.mini)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "macwindow")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text("No open windows on this Space")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("Width")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            HStack(spacing: 2) {
                ForEach(widthOptions, id: \.self) { w in
                    Button("\(Int(w))px") {
                        engine.borderWidth = w
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: engine.borderWidth == w ? .semibold : .regular))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(engine.borderWidth == w ? Color.accentColor.opacity(0.2) : Color.clear)
                    )
                    .foregroundStyle(engine.borderWidth == w ? Color.accentColor : Color.secondary)
                }
            }

            Spacer()

            if !engine.windowOverrides.isEmpty {
                Button("Reset Windows") {
                    engine.clearAllWindowOverrides()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .help("Clear per-window overrides")
            }

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct AppGroupCard: View {
    let group: AppWindowGroup
    @ObservedObject var engine: BorderlineEngine

    private var appDefaultColorID: String? {
        engine.appColors[group.bundleID]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // App-level default row
            HStack(spacing: 7) {
                if let icon = group.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "app.fill")
                        .frame(width: 18, height: 18)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text(group.appName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text("All windows")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 6)

                ColorSwatchStrip(
                    selectedColorID: appDefaultColorID,
                    isInherited: false,
                    onSelect: { color in
                        engine.toggleAppColor(color, for: group.bundleID)
                    },
                    onClear: appDefaultColorID != nil ? {
                        engine.clearAppColor(for: group.bundleID)
                    } : nil
                )
            }

            // Per-window rows
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(group.windows.enumerated()), id: \.element.id) { idx, win in
                    let effective = engine.effectiveColor(for: win.wid, bundleID: win.bundleID)
                    let overridden = engine.isWindowOverridden(win.wid)
                    let inherited = !overridden && effective != nil
                    let displayTitle = win.title.isEmpty
                        ? "Window \(idx + 1)"
                        : win.title

                    HStack(spacing: 6) {
                        Circle()
                            .fill(effective?.swiftUIColor ?? Color.secondary.opacity(0.25))
                            .frame(width: 6, height: 6)
                            .padding(.leading, 4)

                        Text(displayTitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(effective != nil ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(displayTitle)

                        Spacer(minLength: 6)

                        ColorSwatchStrip(
                            selectedColorID: effective?.id,
                            isInherited: inherited,
                            onSelect: { color in
                                engine.toggleWindowColor(color, for: win)
                            },
                            onClear: effective != nil ? {
                                engine.clearWindowColor(for: win)
                            } : nil
                        )
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.leading, 18)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

private struct ColorSwatchStrip: View {
    let selectedColorID: String?
    let isInherited: Bool
    let onSelect: (BorderColor) -> Void
    let onClear: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(BorderColor.presets) { preset in
                let isSelected = selectedColorID == preset.id
                Button {
                    onSelect(preset)
                } label: {
                    ZStack {
                        Circle()
                            .fill(preset.swiftUIColor)
                            .frame(width: 12, height: 12)
                            .opacity(isSelected ? 1.0 : 0.72)

                        if isSelected {
                            Circle()
                                .strokeBorder(
                                    Color.primary.opacity(isInherited ? 0.5 : 0.9),
                                    style: StrokeStyle(
                                        lineWidth: 1.5,
                                        dash: isInherited ? [2, 2] : []
                                    )
                                )
                                .frame(width: 16, height: 16)
                        }
                    }
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(preset.name)
            }

            if let onClear {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .help("Remove border")
            } else {
                Color.clear.frame(width: 14, height: 14)
            }
        }
    }
}

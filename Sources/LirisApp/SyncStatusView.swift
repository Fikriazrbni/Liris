import SwiftUI
import LirisCore

struct SyncStatusView: View {
    @EnvironmentObject private var model: AppModel
    private var color: Color { model.syncNeedsAttention ? .orange.opacity(0.92) : model.accent }

    var body: some View {
        if model.syncNeedsAttention {
            expandedCard
        } else {
            compactBar
        }
    }

    private var compactBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 12)).foregroundStyle(color)
            Text(model.syncHeadline)
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
            if abs(model.offset) > 0.05 {
                Text(String(format: "· %+.1f s", model.offset))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 4)
            versionsMenu
            if model.connected {
                Button { model.loadLyrics(forceRefresh: true) } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10))
                }
                .buttonStyle(.plain).foregroundStyle(Palette.muted).disabled(model.loading)
                .help("Fetch and compare lyrics versions again. Internet access is required.")
                .accessibilityLabel("Check lyrics again")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(color.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.14)))
    }

    private var expandedCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: model.playerTimeHealth == .waiting ? "pause.circle" : "exclamationmark.circle")
                .font(.system(size: 14)).foregroundStyle(color).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.syncHeadline).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                Text(model.syncExplanation).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    .lineSpacing(3).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if abs(model.offset) > 0.05 {
                    Text(String(format: "Saved adjustment: %+.1f s", model.offset)).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 8) {
                versionsMenu
                if model.connected {
                    Button { model.loadLyrics(forceRefresh: true) } label: {
                        Label("Check Again", systemImage: "arrow.clockwise").font(.system(size: 10))
                    }.buttonStyle(.plain).foregroundStyle(Palette.muted).disabled(model.loading)
                        .help("Fetch and compare lyrics versions again. Internet access is required.")
                }
            }
        }
        .padding(11).background(color.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.18)))
    }

    @ViewBuilder private var versionsMenu: some View {
        if let alternatives = model.lyricsResolution?.alternatives, alternatives.count > 1 {
            Menu("Other Versions") {
                ForEach(Array(alternatives.enumerated()), id: \.element.id) { index, record in
                    Button {
                        model.select(record)
                    } label: {
                        Text("\(record.id == model.record?.id ? "✓ " : "")Version \(index + 1) · \(record.albumName?.isEmpty == false ? record.albumName! : record.trackName) · \(TimeLabel.format(record.duration)) · first lyric \(TimeLabel.format(record.lines.first(where: { !$0.text.isEmpty })?.time ?? 0))")
                    }
                }
                if model.lyricsResolution?.savedChoice == true {
                    Divider()
                    Button("Use Automatic Match") { model.useAutomaticLyrics() }
                }
            }.font(.system(size: 10)).menuStyle(.borderlessButton).fixedSize()
        }
    }
}

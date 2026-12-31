import SwiftUI
import LirisCore

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 205)
            Rectangle().fill(Palette.line).frame(width: 1)
            VStack(spacing: 0) {
                header
                if model.audioActivity.isEngaged {
                    AudioCaptureStatusView().padding(.horizontal, 28).padding(.bottom, 12)
                }
                Rectangle().fill(Palette.line).frame(height: 1)
                Group {
                    switch model.section {
                    case .listening: ListeningView()
                    case .search: SearchView()
                    case .appearance: AppearancePage()
                    case .help: ConnectionGuide()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
        }
        .background(Palette.background)
        .tint(model.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(model.accent).frame(width: 36, height: 36)
                    Image(nsImage: LirisMark.image).accessibilityHidden(true).foregroundStyle(Palette.background)
                }
                Text("liris").font(.system(size: 29, weight: .semibold, design: .rounded)).tracking(-1.5)
            }.padding(.bottom, 8)
            Text("A LITTLE CLOSER TO THE MUSIC")
                .font(.system(size: 9, weight: .medium)).tracking(1.1).foregroundStyle(Palette.muted)
                .padding(.bottom, 36)
            Eyebrow(text: "MUSIC LIBRARY").padding(.bottom, 12)
            ForEach([Section.listening, .search, .appearance], id: \.self) { section in
                SidebarNavButton(section: section).padding(.bottom, 6)
            }
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "quote.opening").font(.system(size: 22)).foregroundStyle(model.accent.opacity(0.6))
                Text("A story in\nevery note.").font(.system(size: 20, weight: .medium, design: .serif)).foregroundStyle(.white.opacity(0.75)).lineSpacing(4)
                Text("Take a moment to listen.").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(3)
            }.padding(.bottom, 28)
            SidebarNavButton(section: .help)
            Divider().overlay(Palette.line).padding(.vertical, 16)
            HStack(spacing: 7) {
                Circle().fill(model.accent).frame(width: 5, height: 5)
                Text("NATIVE MAC APP").font(.system(size: 9, weight: .semibold)).tracking(1.1)
                Spacer()
                Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5.0")").font(.system(size: 10)).foregroundStyle(Palette.muted)
            }.foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 22).padding(.top, 52).padding(.bottom, 22)
        .background(Palette.sidebar)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(text: "YOUR EVERYDAY SOUNDTRACK")
                Text(model.section == .listening ? "Your music, word by word." : model.section.rawValue)
                    .font(.system(size: 22, weight: .medium)).tracking(-0.6)
            }
            Spacer()
            if model.demo {
                Text("DEMO · NO AUDIO").font(.system(size: 9, weight: .semibold)).tracking(1)
                    .foregroundStyle(model.accent).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(model.accent.opacity(0.08), in: Capsule())
            }
            if !model.audioActivity.isEngaged {
                Button { model.enableAudioRecognition() } label: {
                    Label("Enable Audio", systemImage: "waveform")
                }
                .buttonStyle(QuietButton())
                .disabled(!model.canStartAudioRecognition)
                .help("Audio recognition is off. Connect Auto to enable system audio identification.")
            }
            Button { model.toggleOverlay() } label: {
                Label(model.overlayVisible ? "Close Overlay" : "Open Overlay", systemImage: "rectangle.on.rectangle")
            }.buttonStyle(QuietButton()).help("Show lyrics above other apps · ⇧⌘L / ⌃⌥L")
        }.padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 18)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle().fill(model.connected || model.demo ? model.accent : Palette.muted).frame(width: 5, height: 5)
            Text(model.status).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
            if let notice = model.transientNotice {
                Text(notice)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.background)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(model.accent, in: Capsule())
                    .transition(.opacity)
            }
            Spacer()
            Text("LYRICS BY LRCLIB").font(.system(size: 9, weight: .medium)).tracking(1.3).foregroundStyle(Palette.muted.opacity(0.7))
        }.padding(.horizontal, 28).padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

private struct SidebarNavButton: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var hovered = false
    let section: Section

    private var active: Bool { model.section == section }

    var body: some View {
        Button { model.section = section } label: {
            HStack(spacing: 10) {
                Image(systemName: section.symbol).font(.system(size: 14)).frame(width: 18)
                Text(section.rawValue).font(.system(size: 12, weight: active ? .semibold : .medium))
                Spacer(minLength: 0)
                if active { Circle().fill(model.accent).frame(width: 5, height: 5) }
            }
            .foregroundStyle(active ? model.accent : hovered ? .white.opacity(0.85) : Palette.muted)
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(active ? model.accent.opacity(0.1) : hovered ? Color.white.opacity(0.04) : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct ListeningView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(spacing: 12) {
                SourceBar()
                if model.hasTrack && !model.demo { SyncStatusView() }
                if let error = model.connectionError { ErrorNotice(message: error, action: "Connection Guide") { model.section = .help } }
                NowPlayingCard()
                LyricStage().frame(maxHeight: .infinity)
                PlaybackBar()
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack { Eyebrow(text: "APPEARANCE"); Spacer(); Image(systemName: "slider.horizontal.3").foregroundStyle(Palette.muted) }
                    AppearanceControls()
                    Divider().overlay(Palette.line)
                    SyncControls()
                    Divider().overlay(Palette.line)
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow(text: "QUICK OPTIONS")
                        SettingSwitchRow(title: "Lock overlay", isOn: $model.overlayLocked)
                        SettingSwitchRow(title: "Auto-hide when paused", isOn: $model.autoHideOverlayWhenPaused)
                        SettingSwitchRow(title: "Menu bar lyrics", isOn: $model.menuBarLyricsEnabled)
                    }
                }.padding(18).frame(maxWidth: .infinity)
            }.frame(width: 256).frame(maxHeight: .infinity)
                .background(Palette.card.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line))
        }.padding(22)
    }
}

struct SourceBar: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Picker("Music source", selection: $model.source) {
                ForEach(MusicSource.allCases) { source in Label(source.rawValue, systemImage: source.symbol).tag(source) }
            }.labelsHidden().frame(width: 151)
            if model.source == .auto {
                Button("Set Up Auto") { model.section = .help }.buttonStyle(QuietButton())
            }
            if model.source == .youtube {
                Picker("Browser", selection: $model.browser) {
                    ForEach(Browser.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(maxWidth: 140)
            }
            Spacer(minLength: 0)
            ConnectionButton().buttonStyle(AccentButton(color: model.accent))
        }
    }
}

struct ConnectionButton: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button(model.connected ? "Disconnect" : "Connect") {
            if model.connected { model.disconnect() } else { model.connect() }
        }
    }
}

struct NowPlayingCard: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(spacing: 16) {
            AlbumArt().frame(width: 78, height: 78)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: model.demo ? "sparkles" : model.source.symbol).font(.system(size: 10))
                    Text(model.demo ? "LIRIS STUDIO · DEMO" : model.hasTrack ? "NOW PLAYING" : "READY TO LISTEN")
                        .font(.system(size: 9, weight: .semibold)).tracking(1.3)
                }.foregroundStyle(model.accent)
                Text(model.title).font(.system(size: model.hasTrack ? 22 : 20, weight: .semibold)).tracking(-0.6).lineLimit(2)
                HStack(spacing: 6) {
                    Text(model.artist).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    if let album = model.snapshot?.album ?? model.record?.albumName, !album.isEmpty {
                        Text("·").foregroundStyle(Palette.muted.opacity(0.5))
                        Text(album).font(.system(size: 11)).foregroundStyle(Palette.muted.opacity(0.75)).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [model.accent.opacity(0.055), Palette.card], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Palette.line))
    }
}

struct AlbumArt: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    LinearGradient(colors: [Color(red: 0.29, green: 0.35, blue: 0.22), Color(red: 0.09, green: 0.16, blue: 0.13), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(model.accent.opacity(0.2)).blur(radius: 16).offset(x: -20, y: -16)
                    ForEach(0..<10, id: \.self) { i in
                        Circle().stroke(model.accent.opacity(i % 3 == 0 ? 0.18 : 0.07), lineWidth: 1)
                            .frame(width: geo.size.width * (0.24 + Double(i) * 0.085))
                    }
                    Circle().fill(model.accent.opacity(0.8)).frame(width: 11, height: 11)
                    Circle().fill(Palette.background).frame(width: 4, height: 4)
                }.frame(width: geo.size.width, height: geo.size.height)
            }
            if let raw = model.snapshot?.artwork, let url = URL(string: raw), url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.09)))
            .accessibilityLabel("Album cover")
    }
}

private struct LyricRowView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var hovered = false
    let index: Int
    let line: LyricLine
    let isActive: Bool
    let isPast: Bool

    private var displayText: String { line.text.isEmpty ? "♪" : line.text }

    var body: some View {
        Button { model.seek(max(0, line.time - model.offset)) } label: {
            ZStack(alignment: .trailing) {
                Text(displayText)
                    .font(.system(size: isActive ? 24 : 20, weight: isActive ? .semibold : .medium))
                    .tracking(-0.4)
                    .multilineTextAlignment(.center)
                    .lineSpacing(5)
                    .foregroundStyle(isActive ? model.accent : hovered ? .white.opacity(0.75) : .white.opacity(isPast ? 0.25 : 0.44))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 44)
                    .padding(.vertical, 6)
                if hovered {
                    Text(TimeLabel.format(line.time))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .padding(.trailing, 10)
                        .transition(.opacity)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isActive ? model.accent.opacity(0.06) : hovered ? Color.white.opacity(0.04) : .clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(!model.canSeek)
        .onHover { hovered = $0 }
        .help(model.canSeek ? "Jump to \(TimeLabel.format(line.time))" : "Change the playback position in YouTube Music")
        .contextMenu {
            if !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Copy Line") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line.text, forType: .string)
                    model.showTransientNotice("Copied lyric line")
                }
            }
            Button("Copy All Lyrics") { model.copyAllLyrics() }
            if model.canSeek {
                Divider()
                Button("Jump to \(TimeLabel.format(line.time))") {
                    model.seek(max(0, line.time - model.offset))
                }
            }
        }
    }
}

struct LyricStage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Eyebrow(text: "BETWEEN THE NOTES")
                Spacer()
                if model.connected && model.playerTimeHealth == .waiting {
                    Label("WAITING FOR CLOCK", systemImage: "pause.circle")
                        .font(.system(size: 9, weight: .semibold)).tracking(0.8)
                        .foregroundStyle(.orange)
                } else if model.loading {
                    ProgressView().controlSize(.mini)
                } else if model.record?.hasSync == true {
                    HStack(spacing: 5) { Circle().frame(width: 4, height: 4); Text("SYNCED LYRICS").tracking(1) }
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(model.accent)
                }
                if model.hasTrack && (!model.lines.isEmpty || !(model.record?.plainLyrics ?? "").isEmpty) {
                    Button { model.copyAllLyrics() } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                    .help("Copy all lyrics")
                    .accessibilityLabel("Copy all lyrics")
                }
            }.padding(.bottom, 6)
            if model.loading {
                Spacer(); ProgressView("Finding lyrics for your song…").font(.system(size: 12)).foregroundStyle(Palette.muted); Spacer()
            } else if let message = model.lyricsError {
                Spacer()
                Image(systemName: "text.magnifyingglass").font(.system(size: 28)).foregroundStyle(Palette.muted).padding(.bottom, 12)
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).lineLimit(4)
                HStack {
                    Button("Find Lyrics") { model.searchQuery = [model.snapshot?.title, model.snapshot?.artist].compactMap { $0 }.joined(separator: " "); model.section = .search }.buttonStyle(QuietButton())
                    Button("Try Again") { model.loadLyrics() }.buttonStyle(QuietButton())
                }.padding(.top, 12)
                Spacer()
            } else if model.record?.instrumental == true {
                Spacer(); Image(systemName: "pianokeys").font(.system(size: 32)).foregroundStyle(model.accent)
                Text("Instrumental track").font(.system(size: 15)).foregroundStyle(Palette.muted).padding(.top, 16); Spacer()
            } else if !model.lines.isEmpty {
                GeometryReader { geometry in
                    ScrollViewReader { reader in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 14) {
                                ForEach(Array(model.lines.enumerated()), id: \.element.id) { index, line in
                                    LyricRowView(
                                        index: index,
                                        line: line,
                                        isActive: index == model.activeIndex,
                                        isPast: index < (model.activeIndex ?? 0)
                                    )
                                    .id(index)
                                }
                            }.padding(.vertical, max(28, geometry.size.height * 0.36))
                        }.scrollIndicators(.hidden)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                            .onChange(of: model.activeIndex) { _, index in
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { reader.scrollTo(index ?? 0, anchor: .center) }
                            }
                            .onAppear { reader.scrollTo(model.activeIndex ?? 0, anchor: .center) }
                            .onChange(of: model.record?.id) { _, _ in reader.scrollTo(model.activeIndex ?? 0, anchor: .center) }
                    }
                }
            } else if let plain = model.record?.plainLyrics, !plain.isEmpty {
                Text("Lyrics are available without timestamps.").font(.system(size: 10)).foregroundStyle(model.accent).padding(.top, 8)
                ScrollView {
                    Text(plain)
                        .font(.system(size: 18, weight: .medium)).lineSpacing(12)
                        .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.75))
                        .textSelection(.enabled)
                        .padding(16).frame(maxWidth: .infinity)
                }
            } else {
                Spacer()
                Image(nsImage: LirisMark.image).resizable().scaledToFit().frame(width: 44).accessibilityHidden(true).foregroundStyle(model.accent.opacity(0.7))
                Text(model.source == .auto && model.connected ? model.status : "Waiting for a song").font(.system(size: model.source == .auto && model.connected ? 16 : 24, weight: .medium, design: .serif)).padding(.top, 17)
                Text(model.connected ? "Play a song in the connected player.\nLyrics will appear when available." : "Choose a music source, then click Connect.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).lineSpacing(5).padding(.top, 8)
                HStack(spacing: 12) {
                    Button("Connection Guide") { model.section = .help }.buttonStyle(QuietButton())
                    Button("Try the Demo") { model.startDemo() }.buttonStyle(QuietButton())
                }.padding(.top, 21)
                Spacer()
            }
        }.padding(.horizontal, 8).padding(.top, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PlaybackBar: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var scrubPosition: Double?
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(TimeLabel.format(model.position)).frame(width: 38, alignment: .leading)
                Slider(value: Binding(get: { scrubPosition ?? model.position }, set: { scrubPosition = $0 }), in: 0...max(1, model.duration), onEditingChanged: { editing in
                    if !editing, let value = scrubPosition { model.seek(value); scrubPosition = nil }
                })
                    .controlSize(.mini).disabled(!model.canSeek || model.duration <= 0).accessibilityLabel("Playback position")
                    .help(model.canSeek ? "Playback position" : "Change the playback position in YouTube Music")
                Text(TimeLabel.format(model.duration)).frame(width: 38, alignment: .trailing)
            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            HStack {
                Button { model.importLRC() } label: { Label("Import LRC", systemImage: "square.and.arrow.down").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted)
                Spacer()
                Button { model.seek(model.position - 5) } label: { Image(systemName: "gobackward.5").font(.system(size: 19)) }
                    .buttonStyle(.plain).disabled(!model.canSeek).accessibilityLabel("Back 5 seconds")
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.background).frame(width: 40, height: 40).background(model.accent, in: Circle())
                }.buttonStyle(.plain).disabled(!model.hasTrack).padding(.horizontal, 13).accessibilityLabel(model.playing ? "Pause" : "Play")
                Button { model.seek(model.position + 5) } label: { Image(systemName: "goforward.5").font(.system(size: 19)) }
                    .buttonStyle(.plain).disabled(!model.canSeek).accessibilityLabel("Forward 5 seconds")
                Spacer()
                Text(model.connected ? "LIVE" : "MANUAL TIMER")
                    .font(.system(size: 9, weight: .semibold)).tracking(1.1).foregroundStyle(Palette.muted).frame(width: 90, alignment: .trailing)
            }
        }.padding(.top, 10).overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

struct ErrorNotice: View {
    let message: String
    var action: String? = nil
    var perform: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.circle").font(.system(size: 11)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if let action { Button(action) { perform?() }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain) }
        }.foregroundStyle(Color.orange.opacity(0.9)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

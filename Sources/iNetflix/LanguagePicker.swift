import SwiftUI

struct LanguagePicker: View {
    @ObservedObject var browser: Browser
    @ObservedObject var history: WatchHistory
    @ObservedObject var session: PlaybackSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("replayInterval") private var globalInterval = 15
    @State private var replay = 0
    @State private var savedReplay = 0
    @State private var document: Int
    @State private var path: String
    @State private var profileKey: String?
    @State private var menu: LanguageMenu?
    @State private var audio = ""
    @State private var subtitles = ""
    @State private var series: LanguageSeries?
    @State private var remember = false
    @State private var saved = ""
    @State private var message: String?
    @State private var request: Request? = .load

    private enum Request { case load, apply }

    init(browser: Browser, history: WatchHistory, session: PlaybackSession) {
        self.browser = browser
        self.history = history
        self.session = session
        _document = State(initialValue: browser.document)
        _path = State(initialValue: browser.url?.path ?? "")
        _profileKey = State(initialValue: history.profileKey)
    }

    private var valid: Bool {
        browser.canShowInfo && !browser.loading && browser.document == document &&
            browser.url?.path == path && history.profileKey == profileKey
    }

    private var requestedAudio: String { remember || menu?.currentAudio != audio ? audio : "" }
    private var requestedSubtitles: String { remember || menu?.currentSubtitles != subtitles ? subtitles : "" }
    private var changingTracks: Bool { !requestedAudio.isEmpty || !requestedSubtitles.isEmpty }

    private func close() {
        if browser.sheet == .languages { browser.sheet = nil }
        else { dismiss() }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Audio & Subtitles").font(.title2.bold())
                Spacer()
                if request == .apply { ProgressView().controlSize(.small).accessibilityLabel("Applying languages") }
            }
            .padding(18)
            Divider()
            Group {
                if let menu {
                    Form {
                        Section {
                            picker("Audio", options: menu.audio, current: menu.currentAudio, selection: $audio)
                            picker("Subtitles", options: menu.subtitles, current: menu.currentSubtitles, selection: $subtitles)
                        } footer: {
                            if !history.recognized {
                                Text("Choose a profile on Netflix Home to remember languages for a series.")
                            }
                        }
                        if let series {
                            Section {
                                Toggle("Remember for \(series.name)", isOn: $remember)
                                if !saved.isEmpty {
                                    HStack {
                                        Text("Saved · \(saved)").foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Forget") {
                                            series.save(audio: "", subtitles: "")
                                            saved = ""
                                            remember = false
                                        }
                                        .accessibilityLabel("Forget saved languages for \(series.name)")
                                    }
                                }
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .disabled(request != nil)
                } else if request == .load {
                    ProgressView("Reading languages from Netflix…")
                } else {
                    ContentUnavailableView {
                        Label("Languages unavailable", systemImage: "captions.bubble")
                    } description: {
                        Text("Netflix didn’t show any available tracks for this title.")
                    } actions: {
                        Button("Try Again") { request = .load }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let series {
                Picker("Smart Replay for \(series.name)", selection: $replay) {
                    Text("Default (\(SmartReplay.interval(globalInterval)) seconds)").tag(0)
                    ForEach(SkipInterval.choices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                .disabled(request != nil)
                .lineLimit(1)
                .padding(.horizontal, 18).padding(.bottom, 12)
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18).padding(.bottom, 10)
            }
            Divider()
            HStack {
                Button("Show in Netflix") {
                    close()
                    session.languages.showMenu(browser: browser)
                }
                .disabled(request != nil)
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction).disabled(request == .apply)
                Button("Apply") { request = .apply }
                    .keyboardShortcut(.defaultAction)
                    .disabled(request != nil || (!changingTracks && replay == savedReplay))
            }
            .padding(18)
        }
        .frame(width: 520, height: 374)
        .interactiveDismissDisabled(request == .apply)
        .onAppear { session.languages.pickerVisible = true }
        .onDisappear { session.languages.pickerVisible = false }
        .onChange(of: valid) { if !valid { close() } }
        .onChange(of: session.title, initial: true) {
            guard valid, series == nil else { return }
            series = LanguageSeries(title: session.title, profileKey: profileKey)
            savedReplay = series?.replayInterval() ?? 0
            replay = savedReplay
            if let choices = series?.saved() {
                saved = [choices["audio"], choices["subtitles"]].compactMap { $0 }
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
        .task(id: request) {
            if let request, valid { await perform(request) }
        }
    }

    private func picker(_ label: String, options: [String], current: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            if current.isEmpty {
                Text(options.isEmpty ? "Unavailable" : "Keep current").tag("")
            }
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
        .disabled(options.isEmpty)
    }

    private func perform(_ action: Request) async {
        message = nil
        if action == .apply && !changingTracks {
            series?.saveReplayInterval(replay)
            close()
            return
        }
        let a = requestedAudio
        let s = requestedSubtitles
        let result = await session.languages.tracks(browser: browser, path: path,
            apply: action == .apply, audio: a, subtitles: s)
        guard !Task.isCancelled, valid else { return }
        request = nil
        if action == .load {
            menu = result
            audio = result?.currentAudio ?? ""
            subtitles = result?.currentSubtitles ?? ""
            return
        }
        guard let result, let confirmation = result.confirmation,
              a == result.verifiedAudio, s == result.verifiedSubtitles else {
            message = "Netflix didn’t confirm every choice. Check the tracks in Netflix before trying again."
            return
        }
        if remember, let series { series.save(audio: a, subtitles: s) }
        if replay != savedReplay { series?.saveReplayInterval(replay) }
        close()
        browser.showNotice(confirmation)
    }
}

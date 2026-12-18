import SwiftUI

/// Speak instead of typing: a microphone beside any field Carnet writes in —
/// a note, the shared side, a question to Maurice. The engine is the Maurice
/// app's (`Services/Dictation.swift`, copied as is): Apple's SpeechAnalyzer on
/// the device where the system has it (iOS 26), the household's server
/// (Whisper) where it hasn't or where the member prefers it, and the old
/// recogniser last — through Apple's servers only after the member said yes
/// here, once.
///
/// What is heard is appended to the field — as it is spoken on the device, at
/// the end from the server — and stays editable: nothing is kept or sent on
/// the member's behalf.
struct DictationMic: View {
    @Binding var text: String
    /// The language being written — the entry's, not the phone's.
    var locale: Locale = .current
    var size: CGFloat = 34

    @Environment(CarnetSession.self) private var session
    @State private var holder = DictationHolder()
    /// What the field held when listening began; the transcript goes after it.
    @State private var base: String?
    /// What dictation last wrote in the field, to tell its words from the
    /// member's own.
    @State private var lastWritten: String?
    @State private var message: String?
    @State private var askConsent = false
    /// The member closed the download note; it stays closed for this wait.
    @State private var downloadNoteClosed = false
    @AppStorage("carnet.dictation.allowServer") private var allowServer = false
    @AppStorage(DictationPrefs.preferHouseholdKey) private var preferHousehold = DictationPrefs.preferHouseholdDefault
    /// The Maurice app's `DictationMode`, by its stored name.
    @AppStorage("maurice.dictationMode") private var dictationMode = ""

    private var dictation: Dictation { holder.dictation }
    private var language: String {
        AppLanguage.locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    var body: some View {
        Button { toggle() } label: {
            Image(systemName: dictation.isListening ? "mic.fill" : "mic")
                .font(.system(size: size * 0.44))
                // The text is on its way from the server, or the recogniser
                // coming up: progress, not a mic that seems to have done nothing.
                .opacity(dictation.isBusy ? 0 : 1)
                .overlay { if dictation.isBusy { ProgressView().controlSize(.small) } }
                .gridControlChrome(size: size, on: dictation.isListening)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dictation.isListening ? L("share.stop_dictation") : L("dictation.dictate"))
        // The first dictation in a language can wait minutes on Apple's
        // model; a spinner alone reads as broken, so say what is happening.
        .popover(isPresented: Binding(get: { dictation.modelDownloadProgress != nil && !downloadNoteClosed },
                                      set: { if !$0 { downloadNoteClosed = true } })) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("dictation.download.title"))
                    .font(.subheadline.weight(.semibold))
                ProgressView(value: dictation.modelDownloadProgress ?? 0)
                Text(L("dictation.download.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding()
            .frame(width: 260)
            .presentationCompactAdaptation(.popover)
        }
        .onChange(of: dictation.modelDownloadProgress == nil) { _, done in
            if done { downloadNoteClosed = false }
        }
        .onChange(of: dictation.transcript) { _, partial in
            guard dictation.isListening, let base else { return }
            text = joined(base, partial)
            lastWritten = text
        }
        .onChange(of: dictation.state) { _, state in
            if case let .failed(failure) = state { report(failure) }
        }
        .onAppear {
            // Have Apple's model fetched before the first dictation needs it —
            // it listens on its own, or previews what the server will hear.
            Dictation.prefetchModel(for: locale)
            dictation.onFinish = { final, _ in
                if let base {
                    // The server writes nothing until the end, and the member
                    // may have typed meanwhile: their words stay, the
                    // dictation follows them.
                    if let lastWritten {
                        // Streamed: rewrite the tail, unless the member edited
                        // it while the last words were being finalised.
                        if text == lastWritten { text = joined(base, final) }
                    } else {
                        text = joined(text == base ? base : text, final)
                    }
                }
                base = nil
                lastWritten = nil
            }
        }
        .onDisappear {
            if dictation.isListening { dictation.stop() }
            dictation.onFinish = nil
        }
        .alert(L("dictation.title"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("common.ok"), role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog(L("dictation.consent.title", language), isPresented: $askConsent, titleVisibility: .visible) {
            Button(L("dictation.consent.send")) {
                allowServer = true
                start()
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(L("dictation.consent.body", language))
        }
    }

    private func toggle() {
        if dictation.state == .transcribing {
            // The words are on their way; nothing to do but wait.
            return
        } else if dictation.state == .preparing {
            // Changed their mind while the recogniser came up.
            dictation.stop()
        } else if dictation.isListening {
            dictation.stop(userStopped: true)
        } else {
            start()
        }
    }

    private func start() {
        base = text
        lastWritten = nil
        // Inside the Maurice app the member's way of dictating, chosen at the
        // first tap on its microphone, holds here too; until they chose,
        // Carnet's own switch does, and nothing is streamed live.
        let household: HouseholdTranscription? = CarnetAPI.authToken.flatMap { token in
            switch dictationMode {
            case "device": return nil
            case "corrected": return HouseholdTranscription(baseURL: CarnetAPI.baseURL, token: token, preferred: true)
            case "live": return HouseholdTranscription(baseURL: CarnetAPI.baseURL, token: token, preferred: true, live: true)
            default: return HouseholdTranscription(baseURL: CarnetAPI.baseURL, token: token, preferred: preferHousehold)
            }
        }
        let names = ["Maurice", "Carnet"] + session.deviceMembers.map(\.display_name)
        dictation.start(locale: locale, allowServer: allowServer,
                        household: household, vocabulary: Array(Set(names)).sorted())
    }

    /// The transcript after what was already written, on its own sentence.
    private func joined(_ base: String, _ heard: String) -> String {
        let said = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return base }
        guard !base.isEmpty else { return said }
        return base.hasSuffix(" ") || base.hasSuffix("\n") ? base + said : base + " " + said
    }

    private func report(_ failure: Dictation.Failure) {
        base = nil
        switch failure {
        case .needsServerConsent: askConsent = true
        case .speechDenied: message = L("dictation.error.speech_denied")
        case .micDenied: message = L("dictation.error.mic_denied")
        case .unavailable: message = L("dictation.error.unavailable")
        case .noOnDeviceModel: message = L("dictation.error.no_offline_model", language)
        case .audioSession: message = L("dictation.error.audio_session")
        case .audioEngine: message = L("dictation.error.audio_engine")
        case .interrupted: message = L("dictation.error.interrupted")
        case .transcriptionFailed: message = L("dictation.error.transcription_failed")
        }
    }
}

/// Dictation preferences shared by the mic and Settings.
enum DictationPrefs {
    /// Send dictation to the household's server (Whisper) even where the
    /// device has a recogniser of its own. On by default since 16 October
    /// 2026: the device previews the words either way, and Whisper's text was
    /// clearly the better one in use.
    static let preferHouseholdKey = "carnet.dictation.preferHousehold"
    static let preferHouseholdDefault = true
}

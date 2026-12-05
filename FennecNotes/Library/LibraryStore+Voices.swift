import Foundation

/// Voice profiles: names given to a speaker are remembered and recognised in later meetings.
extension LibraryStore {
    var voicesURL: URL { configURL.appending(path: "voices.json") }

    func loadVoices() {
        guard let data = try? FileIO.read(voicesURL),
              let list = try? JSONDecoder.iso.decode([VoiceProfile].self, from: data) else {
            if voices.isEmpty == false, !FileManager.default.fileExists(atPath: voicesURL.path) { voices = [] }
            return
        }
        if list != voices { voices = list }
    }

    private func saveVoices(_ list: [VoiceProfile]) {
        voices = list
        do {
            try FileIO.write(try JSONEncoder.pretty.encode(list), to: voicesURL)
        } catch {
            lastError = String(localized: "Stimmprofile konnten nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    /// Adds a voice under a name, or refines the existing profile of that name.
    func learnVoice(name: String, embedding: [Float]) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !embedding.isEmpty else { return }
        var list = voices
        let vector = VoiceMath.normalized(embedding)
        if let index = list.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            var profile = list[index]
            // Running average, so one noisy meeting can't take over the profile.
            let weight = Float(min(profile.samples, 9))
            let merged = zip(profile.embedding, vector).map { ($0 * weight + $1) / (weight + 1) }
            profile.embedding = VoiceMath.normalized(merged)
            profile.samples += 1
            profile.updatedAt = Date()
            list[index] = profile
        } else {
            list.append(VoiceProfile(name: name, embedding: vector))
        }
        saveVoices(list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }

    func deleteVoice(_ profile: VoiceProfile) {
        saveVoices(voices.filter { $0.id != profile.id })
    }

    func deleteAllVoices() {
        saveVoices([])
    }

    // MARK: Per-meeting speaker voices

    func speakerEmbeddings(for meeting: MeetingRef) -> [String: [Float]] {
        guard let data = try? FileIO.read(meeting.url.appending(path: MeetingFiles.speakers)) else { return [:] }
        return (try? JSONDecoder.iso.decode([String: [Float]].self, from: data)) ?? [:]
    }

    func setSpeakerEmbeddings(_ embeddings: [String: [Float]], for meeting: MeetingRef) {
        guard !embeddings.isEmpty else { return }
        try? FileIO.write(try JSONEncoder.pretty.encode(embeddings), to: meeting.url.appending(path: MeetingFiles.speakers))
    }

    /// Unnamed speakers of a meeting with voices that could be theirs. Used when nothing
    /// matched clearly (two similar profiles, or a weaker match), so the user can pick.
    func voiceSuggestions(for meeting: MeetingRef) -> [String: [VoiceSuggestion]] {
        guard !voices.isEmpty else { return [:] }
        let dismissed = Set(meeting.info.dismissedVoiceSuggestions ?? [])
        // A name already given in this meeting isn't offered for another speaker.
        let taken = Set(meeting.info.speakerNames.values.map { $0.lowercased() })
        var result: [String: [VoiceSuggestion]] = [:]
        for (label, embedding) in speakerEmbeddings(for: meeting)
        where meeting.info.speakerNames[label] == nil && !dismissed.contains(label) {
            let options = VoiceMath.suggestions(for: embedding, from: voices).filter { !taken.contains($0.name.lowercased()) }
            if !options.isEmpty { result[label] = options }
        }
        return result
    }

    func dismissVoiceSuggestions(for label: String, in meeting: MeetingRef) {
        updateInfo(meeting) { info in
            var list = info.dismissedVoiceSuggestions ?? []
            if !list.contains(label) { list.append(label) }
            info.dismissedVoiceSuggestions = list
        }
    }

    /// Names the speakers of a fresh meeting whose voices are known. Returns label → name.
    @discardableResult
    func recognizeSpeakers(in meeting: MeetingRef, embeddings: [String: [Float]]) -> [String: String] {
        guard !voices.isEmpty else { return [:] }
        let names = VoiceMath.match(embeddings, against: voices)
        guard !names.isEmpty else { return [:] }
        updateInfo(meeting) { info in
            for (label, name) in names where info.speakerNames[label] == nil { info.speakerNames[label] = name }
        }
        return names
    }
}

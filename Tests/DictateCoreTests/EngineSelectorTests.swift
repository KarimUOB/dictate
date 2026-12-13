import DictateCore
import Testing

@Suite struct EngineSelectorTests {
    @Test func prefersParakeetWhenReady() {
        #expect(EngineSelector.choose(preferred: .parakeet, parakeetReady: true, appleReady: true) == .parakeet)
    }

    @Test func fallsBackToAppleWhenParakeetMissing() {
        #expect(EngineSelector.choose(preferred: .parakeet, parakeetReady: false, appleReady: true) == .apple)
    }

    @Test func appleChosenExplicitly() {
        #expect(EngineSelector.choose(preferred: .apple, parakeetReady: true, appleReady: true) == .apple)
    }

    @Test func fallsBackToParakeetWhenAppleMissing() {
        #expect(EngineSelector.choose(preferred: .apple, parakeetReady: true, appleReady: false) == .parakeet)
    }

    @Test func nilWhenNothingReady() {
        #expect(EngineSelector.choose(preferred: .parakeet, parakeetReady: false, appleReady: false) == nil)
        #expect(EngineSelector.choose(preferred: .apple, parakeetReady: false, appleReady: false) == nil)
    }

    @Test func cohereChosenWhenReady() {
        #expect(EngineSelector.choose(preferred: .cohere, parakeetReady: true, appleReady: true, cohereReady: true) == .cohere)
    }

    @Test func cohereNotReadyFallsBackToAppleThenParakeet() {
        #expect(EngineSelector.choose(preferred: .cohere, parakeetReady: true, appleReady: true, cohereReady: false) == .apple)
        #expect(EngineSelector.choose(preferred: .cohere, parakeetReady: true, appleReady: false, cohereReady: false) == .parakeet)
        #expect(EngineSelector.choose(preferred: .cohere, parakeetReady: false, appleReady: false, cohereReady: false) == nil)
    }

    @Test func cohereIsTheLastFallback() {
        // Loaded for Arabic, it still transcribes a dictation when nothing else is ready.
        #expect(EngineSelector.choose(preferred: .parakeet, parakeetReady: false, appleReady: false, cohereReady: true) == .cohere)
        #expect(EngineSelector.choose(preferred: .apple, parakeetReady: false, appleReady: false, cohereReady: true) == .cohere)
        #expect(EngineSelector.choose(preferred: .parakeet, parakeetReady: false, appleReady: true, cohereReady: true) == .apple)
    }

    @Test func arabicUsedWhenToggledAndReady() {
        #expect(EngineSelector.chooseForLanguage(arabic: true, arabicReady: true, base: .parakeet) == .arabic)
        #expect(EngineSelector.chooseForLanguage(arabic: true, arabicReady: true, base: nil) == .arabic)
    }

    @Test func arabicNotReadyFallsBackToNone() {
        // Arabic speech never goes to an English engine, even a ready one.
        #expect(EngineSelector.chooseForLanguage(arabic: true, arabicReady: false, base: .parakeet) == EngineChoice.none)
        #expect(EngineSelector.chooseForLanguage(arabic: true, arabicReady: false, base: .apple) == EngineChoice.none)
        #expect(EngineSelector.chooseForLanguage(arabic: true, arabicReady: false, base: nil) == EngineChoice.none)
    }

    @Test func baseWhenNotArabic() {
        #expect(EngineSelector.chooseForLanguage(arabic: false, arabicReady: true, base: .parakeet) == .base(.parakeet))
        #expect(EngineSelector.chooseForLanguage(arabic: false, arabicReady: false, base: .apple) == .base(.apple))
        #expect(EngineSelector.chooseForLanguage(arabic: false, arabicReady: true, base: nil) == EngineChoice.none)
    }

    @Test func transcribeDeadlineIsTwentySecondsOrThreeTimesTheAudio() {
        #expect(transcribeDeadline(audioSeconds: 0) == 20)
        #expect(transcribeDeadline(audioSeconds: 5) == 20)
        #expect(transcribeDeadline(audioSeconds: 20.0 / 3) == 20)
        #expect(transcribeDeadline(audioSeconds: 10) == 30)
        #expect(transcribeDeadline(audioSeconds: 60) == 180)
    }
}

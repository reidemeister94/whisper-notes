import Testing
@testable import WhisperNotesLib

struct SupportedLanguageTests {
    /// One entry per language: "Italian default" next to "Italian" read as two choices for the same thing.
    @Test func everyEntryIsARealLanguage() {
        #expect(!SupportedLanguage.all.contains { $0.code == "auto" })
        #expect(!SupportedLanguage.all.contains { $0.name.localizedCaseInsensitiveContains("default") })
    }

    @Test func allContainsEnglish() {
        #expect(SupportedLanguage.all.contains { $0.code == "en" })
    }

    @Test func allContainsItalian() {
        #expect(SupportedLanguage.all.contains { $0.code == "it" })
    }

    @Test func italianIsTheDefault() {
        #expect(SupportedLanguage.defaultCode == "it")
    }

    /// Older versions stored "auto" for Italian; a code the model no longer supports also falls back to the default.
    @Test func aStoredCodeIsKeptOnlyWhenTheModelSupportsIt() {
        #expect(SupportedLanguage.stored("en") == "en")
        #expect(SupportedLanguage.stored("auto") == "it")
        #expect(SupportedLanguage.stored("ru") == "it")
        #expect(SupportedLanguage.stored(nil) == "it")
    }

    @Test func allCodesAreUnique() {
        let codes = SupportedLanguage.all.map(\.code)
        #expect(codes.count == Set(codes).count, "Duplicate language codes found")
    }

    @Test func allNamesAreUnique() {
        let names = SupportedLanguage.all.map(\.name)
        #expect(names.count == Set(names).count, "Duplicate language names found")
    }

    @Test func namedFindsExistingLanguage() {
        let lang = SupportedLanguage.named("en")
        #expect(lang != nil)
        #expect(lang?.name == "English")
    }

    @Test func namedReturnsNilForUnknown() {
        #expect(SupportedLanguage.named("zzz") == nil)
    }

    @Test func identifiable() {
        let lang = SupportedLanguage(code: "en", name: "English")
        #expect(lang.id == "en")
    }

    @Test func hashable() {
        let set: Set<SupportedLanguage> = [
            SupportedLanguage(code: "en", name: "English"),
            SupportedLanguage(code: "en", name: "English"),
            SupportedLanguage(code: "it", name: "Italian"),
        ]
        #expect(set.count == 2)
    }

    @Test func allIsTheCohereLanguageList() {
        // Cohere Transcribe 03-2026 supports 14 languages.
        #expect(SupportedLanguage.all.count == 14)
        #expect(!SupportedLanguage.all.contains { $0.code == "ru" })
    }

    @Test func equalityUsesCodeOnly() {
        let a = SupportedLanguage(code: "en", name: "English")
        let b = SupportedLanguage(code: "en", name: "Different Name")
        #expect(a == b, "Equality should be based on code only")
    }
}

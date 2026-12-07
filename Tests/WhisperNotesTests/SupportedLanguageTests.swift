import XCTest
@testable import WhisperNotesLib

final class SupportedLanguageTests: XCTestCase {
    func testAllContainsAutoDetect() {
        XCTAssertTrue(SupportedLanguage.all.contains { $0.code == "auto" })
    }

    func testAllContainsEnglish() {
        XCTAssertTrue(SupportedLanguage.all.contains { $0.code == "en" })
    }

    func testAllContainsItalian() {
        XCTAssertTrue(SupportedLanguage.all.contains { $0.code == "it" })
    }

    func testAutoDetectIsFirst() {
        XCTAssertEqual(SupportedLanguage.all.first?.code, "auto")
    }

    func testAllCodesAreUnique() {
        let codes = SupportedLanguage.all.map(\.code)
        XCTAssertEqual(codes.count, Set(codes).count, "Duplicate language codes found")
    }

    func testAllNamesAreUnique() {
        let names = SupportedLanguage.all.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "Duplicate language names found")
    }

    func testNamedFindsExistingLanguage() {
        let lang = SupportedLanguage.named("en")
        XCTAssertNotNil(lang)
        XCTAssertEqual(lang?.name, "English")
    }

    func testNamedReturnsNilForUnknown() {
        XCTAssertNil(SupportedLanguage.named("zzz"))
    }

    func testIdentifiable() {
        let lang = SupportedLanguage(code: "en", name: "English")
        XCTAssertEqual(lang.id, "en")
    }

    func testHashable() {
        let set: Set<SupportedLanguage> = [
            SupportedLanguage(code: "en", name: "English"),
            SupportedLanguage(code: "en", name: "English"),
            SupportedLanguage(code: "it", name: "Italian"),
        ]
        XCTAssertEqual(set.count, 2)
    }

    func testAllIsTheCohereLanguageList() {
        // Cohere Transcribe 03-2026 supports 14 languages; "auto" is the Italian default.
        XCTAssertEqual(SupportedLanguage.all.count, 15)
        XCTAssertFalse(SupportedLanguage.all.contains { $0.code == "ru" })
    }

    func testAutoIsItalianDefault() {
        XCTAssertEqual(SupportedLanguage.all.first?.name, "Italian default")
    }

    func testEqualityUsesCodeOnly() {
        let a = SupportedLanguage(code: "en", name: "English")
        let b = SupportedLanguage(code: "en", name: "Different Name")
        XCTAssertEqual(a, b, "Equality should be based on code only")
    }
}

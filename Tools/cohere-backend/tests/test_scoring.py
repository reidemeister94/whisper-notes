"""Italian normalization and error rates: no model, no network."""

import random

import pytest

import scoring


def test_words_ignore_case_and_punctuation_and_split_elisions() -> None:
    assert scoring.words("Ciao, l'ufficio È chiuso!") == ["ciao", "l", "ufficio", "è", "chiuso"]


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("L’auto è un po' vecchia", "l auto è un po vecchia"),
        ("Perché? Perché sì.", "perché perché sì"),
        ("E è e", "e è e"),
        ("un tie-break sul 6-6", "un tie break sul 6 6"),
        ("Il fucile M16", "il fucile m 16"),
        ("circa 10.000 anni fa, 330.000 persone", "circa 10000 anni fa 330000 persone"),
        ("10\u00a0000 abitanti", "10000 abitanti"),
        ("il 3,5% dei voti, poi 60, poi", "il 3,5 per 100 dei voti poi 60 poi"),
        ("nel 2017 100 persone", "nel 2017 100 persone"),
        ("il 06/07 alle 0:30", "il 6 7 alle 0 30"),
        ("sessanta anni, ventitré, trentotto", "60 anni 23 38"),
        ("duemiladiciassette e millenovecentosessantasei", "2017 e 1966"),
        ("diecimila, centomila, duecentocinquanta", "10000 100000 250"),
        ("cento, centouno, centottanta, mille", "100 101 180 1000"),
        ("due milioni di persone", "2 milioni di persone"),
        ("un uomo, una donna e uno solo", "un uomo una donna e uno solo"),
        (
            "ventina, settantenne, percentuale, millennio",
            "ventina settantenne percentuale millennio",
        ),
        ("famiglia trentino centrale accento", "famiglia trentino centrale accento"),
    ],
)
def test_normalize(text: str, expected: str) -> None:
    assert scoring.normalize(text) == expected


@pytest.mark.parametrize(
    ("reference", "hypothesis", "expected"),
    [
        ("il gatto dorme", "Il gatto dorme.", 0.0),
        ("il gatto dorme", "il cane dorme", 1 / 3),
        ("il gatto dorme", "il gatto", 1 / 3),
        ("il gatto", "il gatto dorme sempre", 1.0),
        ("il gatto", "", 1.0),
        ("Durò per 60 anni.", "durò per sessanta anni", 0.0),
        ("circa 10.000 anni fa", "circa diecimila anni fa", 0.0),
    ],
)
def test_word_error_rate(reference: str, hypothesis: str, expected: float) -> None:
    assert scoring.word_error_rate(reference, hypothesis) == pytest.approx(expected)


def test_error_rates_need_reference_words() -> None:
    assert scoring.word_error_rate("", "testo inventato") is None
    assert scoring.char_error_rate("...", "testo inventato") is None


def test_char_error_rate_counts_spaces_on_normalized_text() -> None:
    assert scoring.char_error_rate("Il gatto.", "il gatto") == 0.0
    assert scoring.char_error_rate("il gatto", "il gatti") == pytest.approx(1 / 8)
    assert scoring.char_error_rate("il gatto", "ilgatto") == pytest.approx(1 / 8)


def table_distance(a: str, b: str) -> int:
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        previous, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (x != y))
    return row[-1]


def test_bit_parallel_distance_matches_the_edit_table() -> None:
    rng = random.Random(3)
    for _ in range(500):
        a = "".join(rng.choices("abc ", k=rng.randint(0, 80)))
        b = "".join(rng.choices("abc ", k=rng.randint(0, 80)))
        assert scoring.edit_distance(a, b) == table_distance(a, b), (a, b)


def test_distance_works_on_word_lists() -> None:
    assert scoring.edit_distance(["il", "gatto", "dorme"], ["il", "cane", "dorme", "qui"]) == 2


def test_count_phrase_matches_normalized_words_in_a_row() -> None:
    assert scoring.count_phrase("pull request", "Una Pull-Request, poi una pull request.") == 2
    assert scoring.count_phrase("Next.js", "next js e nextjs") == 1
    assert scoring.count_phrase("AWS", "laws") == 0
    assert scoring.count_phrase("", "testo") == 0

"""Italian text normalization and error rates shared by the benchmark and the evaluation.

Both texts go through the same normalization before they are compared:

- Unicode NFC, lower case; accents are kept, so "è" and "e" are different words.
- Apostrophes split words: "l'auto" becomes "l auto", "po'" becomes "po".
- Punctuation and symbols separate words: "tie-break" becomes "tie break", "M16" "m 16".
- A dot or no-break space between digit groups of three is a thousands separator: "10.000"
  becomes "10000". A decimal comma stays: "3,5" is one word. Leading zeros go: "06" is "6".
- A number written as one word becomes digits: "sessanta" is "60", "duemiladiciassette" is
  "2017". "un", "uno" and "una" alone stay words, because they are mostly articles.
  Larger units stay words: "due milioni" becomes "2 milioni".
- "%" reads "per cento", so "5%" and "cinque per cento" both become "5 per 100".
"""

from __future__ import annotations

import re
import unicodedata
from collections.abc import Hashable, Sequence

UNITS = {
    "zero": 0, "un": 1, "uno": 1, "una": 1, "due": 2, "tre": 3, "tré": 3, "quattro": 4,
    "cinque": 5, "sei": 6, "sette": 7, "otto": 8, "nove": 9, "dieci": 10, "undici": 11,
    "dodici": 12, "tredici": 13, "quattordici": 14, "quindici": 15, "sedici": 16,
    "diciassette": 17, "diciotto": 18, "diciannove": 19,
}  # fmt: skip
TENS = {
    "venti": 20, "trenta": 30, "quaranta": 40, "cinquanta": 50, "sessanta": 60,
    "settanta": 70, "ottanta": 80, "novanta": 90,
}  # fmt: skip
ARTICLES = {"un", "uno", "una"}
APOSTROPHES = str.maketrans({"’": "'", "‘": "'", "`": "'", "´": "'"})
THOUSANDS = re.compile(r"(?<=\d)[.\u00a0\u202f](?=\d{3}(?!\d))")
TOKEN = re.compile(r"\d+(?:,\d+)?|[^\W\d_]+")


def below_100(word: str) -> int | None:
    if word in UNITS:
        return UNITS[word]
    for name, value in TENS.items():
        # The tens drop their last vowel before "uno" and "otto": "ventuno", "trentotto".
        for stem in (name, name[:-1]):
            rest = word.removeprefix(stem)
            if rest != word and (rest == "" and stem == name or 0 < UNITS.get(rest, 0) < 10):
                return value + UNITS.get(rest, 0)
    return None


def below_1000(word: str) -> int | None:
    if "cent" not in word:
        return below_100(word)
    left, rest = word.split("cent", 1)
    hundreds = 1 if left == "" else UNITS.get(left, 0)
    if not 0 < hundreds < 10:
        return None
    # "cento" drops its "o" before "ottanta": "centottanta".
    tail = 0 if rest in ("", "o") else below_100(rest) or below_100(rest.removeprefix("o"))
    return None if tail is None else hundreds * 100 + tail


def number_value(word: str) -> int | None:
    """The value of an Italian cardinal written as one word, or None."""
    if word.startswith("mille"):
        rest = word.removeprefix("mille")
        tail = 0 if rest == "" else below_1000(rest)
        return None if tail is None else 1000 + tail
    if "mila" in word:
        left, rest = word.split("mila", 1)
        thousands = below_1000(left) if left else None
        tail = 0 if rest == "" else below_1000(rest)
        return None if thousands is None or tail is None else thousands * 1000 + tail
    return below_1000(word)


def normalize_word(word: str) -> str:
    if word.isdigit():
        return str(int(word))
    value = None if word in ARTICLES else number_value(word)
    return word if value is None else str(value)


def words(text: str) -> list[str]:
    text = unicodedata.normalize("NFC", text).lower().translate(APOSTROPHES)
    text = THOUSANDS.sub("", text.replace("%", " per cento "))
    return [normalize_word(token) for token in TOKEN.findall(text)]


def normalize(text: str) -> str:
    return " ".join(words(text))


def count_phrase(phrase: str, text: str) -> int:
    """How often the normalized words of `phrase` appear in a row in `text`."""
    target, found = words(phrase), words(text)
    size = len(target)
    return sum(found[i : i + size] == target for i in range(len(found) - size + 1)) if size else 0


def edit_distance(reference: Sequence[Hashable], hypothesis: Sequence[Hashable]) -> int:
    """Levenshtein distance with the bit-parallel algorithm of Myers and Hyyrö.

    One integer holds a whole column of the edit table, so an eight-minute transcript
    (about 7,000 characters) costs 7,000 big-integer steps instead of 49 million cells.
    """
    if not reference:
        return len(hypothesis)
    full, top = (1 << len(reference)) - 1, 1 << (len(reference) - 1)
    match: dict[Hashable, int] = {}
    for i, symbol in enumerate(reference):
        match[symbol] = match.get(symbol, 0) | 1 << i
    plus, minus, distance = full, 0, len(reference)
    for symbol in hypothesis:
        eq = match.get(symbol, 0)
        xv = eq | minus
        xh = ((((eq & plus) + plus) & full) ^ plus) | eq
        hplus = minus | (~(xh | plus) & full)
        hminus = plus & xh
        distance += (hplus & top != 0) - (hminus & top != 0)
        hplus = (hplus << 1 | 1) & full
        hminus = (hminus << 1) & full
        plus = hminus | (~(xv | hplus) & full)
        minus = hplus & xv
    return distance


def word_error_rate(reference: str, hypothesis: str) -> float | None:
    """Word edits divided by the reference length; None without reference words."""
    ref = words(reference)
    return edit_distance(ref, words(hypothesis)) / len(ref) if ref else None


def char_error_rate(reference: str, hypothesis: str) -> float | None:
    """Character edits on the normalized texts, spaces included, over the reference length."""
    ref = normalize(reference)
    return edit_distance(ref, normalize(hypothesis)) / len(ref) if ref else None

"""Vocabulary boosting without MLX: the phrase tree, its per-row states and the tokenized forms."""

from types import SimpleNamespace

import cohere_transcribe as backend

W = 6.0
OTHER = 99  # A token in no phrase.


def bonus_of(trie: backend.BoostTrie, state: int) -> dict[int, float]:
    return {t: b for t, b in zip(trie.columns, trie.bonus[state], strict=True) if b}


def walk(trie: backend.BoostTrie, tokens: list[int]) -> list[int]:
    states = [0]
    for token in tokens:
        states += trie.advance(states[-1:], [token])
    return states[1:]


def test_only_tokens_that_continue_a_phrase_get_the_bonus() -> None:
    trie = backend.build_trie([[1, 2, 3], [1, 4], [5, 6]], W)
    assert bonus_of(trie, 0) == {}  # No first token is boosted.
    after_1, after_1_2 = walk(trie, [1, 2])
    assert bonus_of(trie, after_1) == {2: W, 4: W}
    assert bonus_of(trie, after_1_2) == {3: W}


def test_a_finished_phrase_returns_to_the_root_and_a_break_may_start_another() -> None:
    trie = backend.build_trie([[1, 2, 3], [5, 6]], W)
    *_, done = walk(trie, [1, 2, 3])
    assert bonus_of(trie, done) == {}
    assert walk(trie, [1, 2, 3, OTHER])[-1] == 0
    # A token that breaks a phrase but starts another moves into that one.
    broken = walk(trie, [1, 5])[-1]
    assert bonus_of(trie, broken) == {6: W}
    assert walk(trie, [1, OTHER, 2])[-1] == 0


def test_each_row_keeps_its_own_state() -> None:
    trie = backend.build_trie([[1, 2, 3], [5, 6]], W)
    states = trie.advance([0, 0, 0], [1, 5, OTHER])
    assert [bonus_of(trie, s) for s in states] == [{2: W}, {6: W}, {}]
    states = trie.advance(states, [2, 7, 1])
    assert [bonus_of(trie, s) for s in states] == [{3: W}, {}, {2: W}]


def test_tables_have_one_row_per_state_and_a_column_for_other_tokens() -> None:
    trie = backend.build_trie([[3, 1], [3, 2]], W)
    assert trie.columns == [1, 2, 3]
    assert len(trie.bonus) == len(trie.next) == 4  # Root, 3, 3-1, 3-2.
    assert all(len(row) == 3 for row in trie.bonus)
    assert all(len(row) == 4 and row[-1] == 0 for row in trie.next)


def test_no_phrases_give_an_empty_tree() -> None:
    trie = backend.build_trie([], W)
    assert trie.columns == [] and trie.bonus == [[]] and trie.next == [[0]]


class WordTokenizer:
    """Encodes as SentencePiece does here: a word start carries "▁", and "'" splits off."""

    def __init__(self) -> None:
        self.vocab: dict[str, int] = {"'": 1, "▁'": 2}

    def token_to_id(self, piece: str) -> int:
        return self.vocab.setdefault(piece, len(self.vocab) + 1)

    def encode(self, text: str, add_special_tokens: bool) -> SimpleNamespace:
        assert add_special_tokens is False
        pieces = []
        for word in text.split(" "):
            if word.startswith("'"):
                pieces += ["▁'", *list(word[1:])]
            else:
                pieces += ["▁" + word[0], *list(word[1:])]
        return SimpleNamespace(ids=[self.token_to_id(p) for p in pieces])


def test_phrases_are_encoded_after_a_space_and_after_an_apostrophe_also_capitalized() -> None:
    tokenizer = WordTokenizer()
    ids = tokenizer.token_to_id
    sequences = backend.boost_sequences(tokenizer, ["pull req", " AWS ", "", "AWS"])
    assert sequences == [
        [ids("▁p"), ids("u"), ids("l"), ids("l"), ids("▁r"), ids("e"), ids("q")],
        [ids("'"), ids("p"), ids("u"), ids("l"), ids("l"), ids("▁r"), ids("e"), ids("q")],
        [ids("▁P"), ids("u"), ids("l"), ids("l"), ids("▁r"), ids("e"), ids("q")],
        [ids("'"), ids("P"), ids("u"), ids("l"), ids("l"), ids("▁r"), ids("e"), ids("q")],
        [ids("▁A"), ids("W"), ids("S")],
        [ids("'"), ids("A"), ids("W"), ids("S")],
    ]


def test_an_apostrophe_form_needs_the_apostrophe_on_its_own() -> None:
    class Merging(WordTokenizer):
        def encode(self, text: str, add_special_tokens: bool) -> SimpleNamespace:
            if text.startswith("'") and text != "'":  # Merged: no apostrophe form.
                return SimpleNamespace(ids=[self.token_to_id("▁'x")])
            return super().encode(text, add_special_tokens)

    tokenizer = Merging()
    sequences = backend.boost_sequences(tokenizer, ["Go"])
    assert sequences == [[tokenizer.token_to_id("▁G"), tokenizer.token_to_id("o")]]

import json
import unittest

from score import CLIPS, edits, parse, words


class ScoreTests(unittest.TestCase):
    def test_normalization_and_missing_words(self):
        self.assertEqual(words("Forty-two, SEVENTEEN and twenty five."), words("42, 17 and 25"))
        self.assertEqual(edits(words("before the next public meeting"), words("meeting")), 4)
        self.assertEqual(edits([], words("Thank you.")), 2)
        self.assertEqual(edits(words("deploy Docker"), words("deploy doctor")), 1)

    def test_complete_trials_required(self):
        rows = ["FLINT_RESULT " + json.dumps(dict(id=clip, run=n, ms=2, rss=20, text=""))
                for clip in CLIPS for n in range(1, 4)]
        self.assertEqual(len(parse("\n".join(rows))), 18)
        for invalid in [rows[:-1], rows + rows[:1], rows[1:] + rows[1:2]]:
            with self.assertRaises(ValueError):
                parse("\n".join(invalid))
